#!/usr/bin/env ruby
# Add Extra Tools to the LiveContainer host target.
#
# This script does six things and stops on the first problem:
#   1. Relaxes one outdated xcodeproj schema check (see below).
#   2. Adds Sources/ExtraTools/**/*.swift to the LiveContainerSwiftUI target,
#      which compiles LCTabView.swift and Shared.swift.
#   3. Adds the Extra Tools tab to the host tab bar (two exact-match patches).
#   4. Keeps the app group lookup and the guest hook from crashing on an
#      unsigned build (three exact-match patches).
#   5. Stops a crash when SideStore's database could not open, and accepts the
#      anisette server handed over by Side by Side (two exact-match patches).
#   6. Adds Loopback.conf and SideStore.conf to the host Resources.
#
# The patches are exact matches against the pinned LiveContainer commit. If
# upstream text changes, the build fails here instead of producing a broken app.

require 'xcodeproj'

# ------------------------------------------------------- xcodeproj compatibility
#
# Xcodeproj 1.28.1 models PBXFileSystemSynchronizedGroupBuildPhaseMembershipExceptionSet
# with only two build phase classes (Sources and CopyFiles). A project written by a
# newer Xcode may point one of these exception sets at a PBXHeadersBuildPhase, and
# the gem then raises:
#
#   Type checking error: got PBXHeadersBuildPhase for attribute buildPhase
#   (owner class: PBXFileSystemSynchronizedGroupBuildPhaseMembershipExceptionSet)
#
# while it opens the project. LiveContainer's project does this. Accept any
# PBXBuildPhase subclass for that attribute before the project is opened.
module ExtraToolsXcodeprojCompatibility
  def self.apply!
    object_module = Xcodeproj::Project::Object
    exception_set = object_module::PBXFileSystemSynchronizedGroupBuildPhaseMembershipExceptionSet
    phases = [
      object_module::PBXSourcesBuildPhase,
      object_module::PBXResourcesBuildPhase,
      object_module::PBXHeadersBuildPhase,
      object_module::PBXFrameworksBuildPhase,
      object_module::PBXCopyFilesBuildPhase,
      object_module::PBXShellScriptBuildPhase,
    ]
    # `has_one` and `attribute` are private class methods of the object DSL.
    # Drop the strict buildPhase entry first, then declare a wider one.
    declared = exception_set.instance_variable_get(:@attributes) || []
    declared.reject! { |attribute| attribute.plist_name == 'buildPhase' }
    exception_set.send(:has_one, :build_phase, phases)

    # Newer Xcode writes this key. Keep it so a save does not drop it.
    unless declared.map(&:plist_name).include?('attributesByRelativePath')
      exception_set.send(:attribute, :attributes_by_relative_path, Hash)
    end
    exception_set.instance_variable_set(:@full_attributes, nil)

    # `display_name` calls `build_phase.name`, and a sources or headers phase
    # has no name. Use a fixed label: it only feeds comments in the project.
    exception_set.class_eval do
      def display_name
        'File system synchronized group build phase exceptions'
      end
    end

    puts '==> xcodeproj: buildPhase accepts every build phase class in synchronized group exception sets'
  end
end

ExtraToolsXcodeprojCompatibility.apply!

root = File.expand_path('..', __dir__)
lc   = File.join(root, 'Sources/LiveContainer/Upstream')
ext  = File.join(root, 'Sources/ExtraTools')
proj = File.join(lc, 'LiveContainer.xcodeproj')

abort "error: #{proj} not found" unless Dir.exist?(proj)
abort "error: #{ext} not found" unless Dir.exist?(ext)

# ---------------------------------------------------------------- host patches

SHARED = File.join(lc, 'LiveContainerSwiftUI/Utilities/Shared.swift')
TABVIEW = File.join(lc, 'LiveContainerSwiftUI/Views/LCTabView.swift')

enum_before = [
  'public enum LCTabIdentifier: Hashable {',
  '    case sources',
  '    case apps',
  '    case tweaks',
  '    case settings',
  '}',
].join("\n")

enum_after = [
  'public enum LCTabIdentifier: Hashable {',
  '    case sources',
  '    case apps',
  '    case tweaks',
  '    case settings',
  '    case extraTools',
  '}',
].join("\n")

tab_anchor = "            LCSettingsView()\n"

tab_indent = ' ' * 12
tab_insert = [
  "#{tab_indent}ExtraToolsRootView()",
  "#{tab_indent}    .tabItem {",
  "#{tab_indent}        Label(\"Extra Tools\", systemImage: \"square.grid.2x2\")",
  "#{tab_indent}    }",
  "#{tab_indent}    .tag(LCTabIdentifier.extraTools)",
  '',
].join("\n")

def patch(path, marker, before, after, label)
  abort "error: #{path} not found" unless File.exist?(path)
  # A marker that is also in the unpatched text would always report "already
  # applied" and silently skip the patch.
  abort "error: #{label}: the marker also matches the unpatched text" if before.include?(marker)

  text = File.read(path)

  if text.include?(marker)
    puts "==> #{label}: already applied"
    return
  end

  count = text.scan(before).size
  abort "error: #{label}: expected exactly one match in #{path}, found #{count}. Upstream changed; update scripts/integrate-extratools.rb." unless count == 1

  File.write(path, text.sub(before, after))
  puts "==> #{label}: patched"
end

patch(SHARED, 'case extraTools', enum_before, enum_after, 'tab identifier')
patch(TABVIEW, 'ExtraToolsRootView()', tab_anchor, tab_insert + tab_anchor, 'Extra Tools tab')

# ------------------------------------------------------------ app group safety
#
# The host is built unsigned, so it carries no app group entitlement. Then
# +[LCSharedUtils appGroupID] finds no group and the host starts no guest with
# an app group path. A guest app asks for that group, and the guest hook passes
# the nil path to -[NSURL fileURLWithPath:], which raises
# "nil string parameter" and kills the guest at launch. Two patches keep the
# lookup and the hook safe when there is no app group.

APP_GROUP_LOOKUP = File.join(lc, 'LiveContainer/LCSharedUtils.m')
GUEST_FS_HOOK = File.join(lc, 'LiveContainer/Tweaks/NSFileManager+GuestHooks.m')

group_list_before = <<'OBJ'
        NSArray* possibleAppGroups = @[
            [@"group.com.SideStore.SideStore" stringByAppendingPathExtension:[self teamIdentifier]],
            [@"group.com.rileytestut.AltStore" stringByAppendingPathExtension:[self teamIdentifier]]
        ];
OBJ

group_list_after = <<'OBJ'
        // stringByAppendingPathExtension: raises on a nil team id, and an
        // unsigned build has no team id. Build the list without that call.
        NSString *team = [self teamIdentifier];
        NSMutableArray<NSString *> *possibleAppGroups = [NSMutableArray array];
        // Auto-detect whatever App Group the signer actually granted, plus the
        // neutral default used by ALTAppGroups. Entitlement fallback below
        // covers any group the signer adds that is not in this list.
        for (NSString *base in @[@"group.com.unifiedsideload.host", @"group.com.SideStore.SideStore", @"group.com.rileytestut.AltStore"]) {
            [possibleAppGroups addObject:team.length ? [base stringByAppendingPathExtension:team] : base];
        }
OBJ

hook_return_before = <<'OBJ'
    if([groupIdentifier isEqualToString:[NSClassFromString(@"LCSharedUtils") appGroupID]]) {
        return [NSURL fileURLWithPath: NSUserDefaults.lcAppGroupPath];
    }
OBJ

hook_return_after = <<'OBJ'
    // lcAppGroupPath is nil when the host has no app group, and
    // -[NSURL fileURLWithPath:] raises on a nil path. Fall through instead.
    NSString *lcGroupPath = NSUserDefaults.lcAppGroupPath;
    if(lcGroupPath.length && [groupIdentifier isEqualToString:[NSClassFromString(@"LCSharedUtils") appGroupID]]) {
        return [NSURL fileURLWithPath:lcGroupPath];
    }
OBJ

hook_home_before = <<'OBJ'
        result = [NSURL fileURLWithPath:[NSString stringWithFormat:@"%s/Documents/Data/AppGroup/%@", getenv("LC_HOME_PATH"), groupIdentifier]];
OBJ

hook_home_after = <<'OBJ'
        const char *lcHome = getenv("LC_HOME_PATH");
        result = [NSURL fileURLWithPath:[NSString stringWithFormat:@"%s/Documents/Data/AppGroup/%@", lcHome ? lcHome : "", groupIdentifier]];
OBJ

patch(APP_GROUP_LOOKUP, 'possibleAppGroups = [NSMutableArray array]',
      group_list_before, group_list_after, 'app group lookup without a team id')
patch(GUEST_FS_HOOK, 'NSString *lcGroupPath = NSUserDefaults.lcAppGroupPath',
      hook_return_before, hook_return_after, 'guest hook without an app group path')
patch(GUEST_FS_HOOK, 'const char *lcHome = getenv',
      hook_home_before, hook_home_after, 'guest hook without LC_HOME_PATH')

# Do not add a fallback folder to +[LCSharedUtils appGroupPath] on its own.
# LCBootstrap.m asks NSFileManager for the group container directly, so the UI
# and the guest launcher would disagree about where shared apps live.

# ------------------------------------------------------ built-in SideStore hooks
#
# LiveContainer does not install its app group file hook for SideStore
# (`if(!isSideStore)` in LCBootstrap.m). Without a granted app group, SideStore
# refuses to open its database, and a later save raises an NSException that
# Swift's `try` cannot catch: "no persistent stores ... cannot perform a save".
# The guard turns that one case into an ordinary error.

SIDESTORE_HOOKS = File.join(lc, 'SideStoreSupport/SideStoreHooks.m')

save_guard_before = <<'OBJ'
NSURL* SideStoreSource_hook_altStoreSourceURL(id self, SEL cmd) {
OBJ

save_guard_after = <<'OBJ'
@import CoreData;

@implementation NSManagedObjectContext(SideStoreHooks)

- (BOOL)lc_save:(NSError **)error {
    // Only a root context with changes writes to the store, and only that raises.
    NSPersistentStoreCoordinator *coordinator = self.parentContext ? nil : self.persistentStoreCoordinator;
    if (coordinator && coordinator.persistentStores.count == 0 && self.hasChanges) {
        NSLog(@"[SideStoreSupport] Save skipped: the database never opened.");
        if (error) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreOpenError userInfo:@{
                NSLocalizedDescriptionKey: @"SideStore's database is not open, so nothing was saved. Sign this app again with a signer that grants an App Group.",
            }];
        }
        return NO;
    }
    return [self lc_save:error];
}

@end

NSURL* SideStoreSource_hook_altStoreSourceURL(id self, SEL cmd) {
OBJ

install_before = <<'OBJ'
    swizzleClassMethod(NSBundle.class, @selector(baseAltStoreAppGroupID), @selector(hook_baseAltStoreAppGroupID));
OBJ

install_after = <<'OBJ'
    swizzleClassMethod(NSBundle.class, @selector(baseAltStoreAppGroupID), @selector(hook_baseAltStoreAppGroupID));
    swizzle(NSManagedObjectContext.class, @selector(save:), @selector(lc_save:));

    // Side by Side leaves the anisette server it signed in with.
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                    object:nil
                                                     queue:nil
                                                usingBlock:^(NSNotification *notification) {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].lastObject;
        NSURL *file = [documents URLByAppendingPathComponent:@"ExtraToolsHandoff.plist"];
        NSString *url = [NSDictionary dictionaryWithContentsOfURL:file][@"anisetteURL"];
        if (url.length) {
            [NSUserDefaults.standardUserDefaults setObject:url forKey:@"menuAnisetteURL"];
            [NSUserDefaults.standardUserDefaults setBool:NO forKey:@"useOnDeviceAnisette"];
            [NSFileManager.defaultManager removeItemAtURL:file error:nil];
        }
    }];
OBJ

patch(SIDESTORE_HOOKS, 'lc_save:(NSError', save_guard_before, save_guard_after, 'SideStore save guard')
patch(SIDESTORE_HOOKS, 'ExtraToolsHandoff.plist', install_before, install_after, 'SideStore hook installation')

# ----------------------------------------------------------------- project edit

project = Xcodeproj::Project.open(proj)
app_target = project.targets.find { |t| t.name == 'LiveContainer' }
abort 'error: no LiveContainer target' unless app_target
abort 'error: no app sources build phase' unless app_target.source_build_phase

# LCTabView.swift and Shared.swift live in the LiveContainerSwiftUI framework
# target, which owns its folder as a file system synchronized group. Code that
# the tab bar calls must compile in that module, so the Extra Tools sources go
# there. The app target still carries the Extra Tools resources.
ui_target = project.targets.find { |t| t.name == 'LiveContainerSwiftUI' }
abort 'error: no LiveContainerSwiftUI target' unless ui_target
abort 'error: no framework sources build phase' unless ui_target.source_build_phase

group = project.main_group.find_subpath('ExtraTools', true)
group.set_source_tree('SOURCE_ROOT')
group.set_path(File.join('..', '..', 'ExtraTools'))

added = 0
Dir.glob(File.join(ext, '**', '*.swift')).sort.each do |path|
  relative = path.sub("#{ext}/", '')
  ref = group.files.find { |f| f.path == relative } || group.new_reference(relative)

  next if ui_target.source_build_phase.files.any? { |bf| bf.file_ref == ref }

  ui_target.add_file_references([ref])
  added += 1
end
if added.zero?
  puts '==> Extra Tools sources were already in the target'
else
  puts "==> added #{added} Extra Tools source files"
end

# Build settings that the Extra Tools sources need. The framework and the app
# must agree on the deployment target, because the app embeds the framework.
[app_target, ui_target].each do |target|
  target.build_configurations.each do |config|
    config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.4'
    config.build_settings['SWIFT_VERSION'] = '5.0'
    config.build_settings['SWIFT_STRICT_CONCURRENCY'] = 'minimal'
    config.build_settings['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'x86_64'
  end
end

# Bundle files: Loopback.conf and SideStore.conf are copied into
# LiveContainer/Resources by scripts/build-ipa.sh before this script runs.
# Upstream's "Resources" folder is a file system synchronized group, so the
# files get their own plain group and resource entries instead of being added
# under that synchronized group.
configs_group = project.main_group.find_subpath('ExtraToolsConfigs', true)
configs_group.set_source_tree('<group>')
configs_group.set_path('Resources')

%w[Loopback.conf SideStore.conf].each do |conf|
  path = File.join(lc, 'Resources', conf)
  abort "error: #{path} missing (run scripts/build-ipa.sh)" unless File.exist?(path)
  next if app_target.resources_build_phase.files.any? { |bf| File.basename(bf.file_ref&.path.to_s) == conf }

  ref = configs_group.files.find { |f| f.path == conf } || configs_group.new_reference(conf)
  app_target.add_resources([ref])
  puts "==> bundled #{conf}"
end

project.save
puts '==> LiveContainer project updated'
