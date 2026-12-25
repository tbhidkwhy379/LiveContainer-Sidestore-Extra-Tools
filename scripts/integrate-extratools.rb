#!/usr/bin/env ruby
# Add Extra Tools to the LiveContainer host target.
#
# This script does seven things and stops on the first problem:
#   1. Relaxes one outdated xcodeproj schema check (see below).
#   2. Adds Sources/ExtraTools/**/*.swift to the LiveContainerSwiftUI target,
#      which compiles LCTabView.swift and Shared.swift.
#   3. Adds the Extra Tools tab to the host tab bar (two exact-match patches).
#   4. Keeps the app group lookup and the guest hook from crashing on an
#      unsigned build (three exact-match patches).
#   5. Stops a crash when SideStore's database could not open, and accepts the
#      anisette server handed over by Side by Side (two exact-match patches).
#   6. Adds Loopback.conf and SideStore.conf to the host Resources.
#   7. Adds Sources/ExtraToolsHost (Shortcuts intents) to the app target.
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

# ------------------------------------------- align App Group entitlements
#
# The host, the widget and the built-in SideStore all use one App Group id:
# group.com.SideStore.SideStore. It matches Info.plist ALTAppGroups and the
# SideStoreSupport hook, so the signer grant and the runtime lookup agree.
# Upstream lists an extra AltStore group in the host and extension
# entitlements. Remove it so host and widget carry the same group value.

ENTITLEMENTS = File.join(lc, 'entitlements.xml')
LAUNCH_ENTITLEMENTS = File.join(lc, 'LaunchAppExtension/LaunchAppExtension.entitlements')
SHARE_ENTITLEMENTS = File.join(lc, 'ShareExtension/ShareExtension.entitlements')
PROCESS_ENTITLEMENTS = File.join(lc, 'LiveProcess/LiveProcess.entitlements')

entitlements_before = <<"XML"
\t<key>com.apple.security.application-groups</key>
\t<array>
\t\t<string>$(APP_GROUP_SIDESTORE)</string>
\t\t<string>$(APP_GROUP_ALTSTORE)</string>
\t</array>
XML

entitlements_after = <<"XML"
\t<!-- ExtraTools: keep one App Group value, matching ALTAppGroups and the widget. -->
\t<key>com.apple.security.application-groups</key>
\t<array>
\t\t<string>$(APP_GROUP_SIDESTORE)</string>
\t</array>
XML

[
  [ENTITLEMENTS, 'host App Group entitlement'],
  [LAUNCH_ENTITLEMENTS, 'LaunchAppExtension App Group entitlement'],
  [SHARE_ENTITLEMENTS, 'ShareExtension App Group entitlement'],
  [PROCESS_ENTITLEMENTS, 'LiveProcess App Group entitlement'],
].each do |path, label|
  patch(path, 'ExtraTools: keep one App Group value',
        entitlements_before, entitlements_after, label)
end

# ------------------------------------------------------------ app group safety
#
# The host is built unsigned, so +[LCSharedUtils appGroupID] can find no
# granted group. Then the host starts no guest with an app group path, and a
# guest app asks for that group. The guest hook passes the nil path to
# -[NSURL fileURLWithPath:], which raises "nil string parameter" and kills
# the guest at launch. These patches keep the lookup and the hook safe.
#
# The lookup checks ALTAppGroups, the embedded provisioning profile and the
# process entitlements first, including the team-suffixed group names that
# free Apple ID signers can grant. Hard-coded names are the last fallback.

APP_GROUP_LOOKUP = File.join(lc, 'LiveContainer/LCSharedUtils.m')
GUEST_FS_HOOK = File.join(lc, 'LiveContainer/Tweaks/NSFileManager+GuestHooks.m')

group_list_before = <<'OBJ'
        NSArray* possibleAppGroups = @[
            [@"group.com.SideStore.SideStore" stringByAppendingPathExtension:[self teamIdentifier]],
            [@"group.com.rileytestut.AltStore" stringByAppendingPathExtension:[self teamIdentifier]]
        ];
OBJ

group_list_after = <<'OBJ'
        // Read the granted group from ALTAppGroups, the provisioning profile
        // and the process entitlements, then try the expected names.
        NSArray<NSString *> *possibleAppGroups = [self lcAppGroupCandidates];
OBJ

app_group_method_before = <<'OBJ'
+ (NSString *)appGroupID {
    static dispatch_once_t once;
    static NSString *appGroupID = @"Unknown";
OBJ

app_group_method_after = <<'OBJ'
+ (NSArray<NSString *> *)lcAppGroupCandidates {
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    void (^add)(id) = ^(id value) {
        if (![value isKindOfClass:NSString.class] || [value length] == 0) {
            return;
        }
        NSString *group = (NSString *)value;
        if (![candidates containsObject:group]) {
            [candidates addObject:group];
        }
    };

    NSString *team = [self teamIdentifier];
    void (^addWithTeamSuffix)(id) = ^(id value) {
        add(value);
        if ([value isKindOfClass:NSString.class] && team.length) {
            add([(NSString *)value stringByAppendingPathExtension:team]);
        }
    };

    // ALTAppGroups from Info.plist and the embedded provisioning profile. In
    // an app extension, the host app bundle holds those values.
    NSBundle *hostBundle = lcMainBundle ?: NSBundle.mainBundle;
    NSMutableArray<NSBundle *> *groupBundles = [NSMutableArray array];
    if (hostBundle) {
        [groupBundles addObject:hostBundle];
    }
    if ([hostBundle.bundlePath.pathExtension isEqualToString:@"appex"]) {
        NSBundle *parentBundle = [NSBundle bundleWithURL:[[hostBundle.bundleURL URLByDeletingLastPathComponent] URLByDeletingLastPathComponent]];
        if (parentBundle && ![groupBundles containsObject:parentBundle]) {
            [groupBundles addObject:parentBundle];
        }
    }
    for (NSBundle *groupBundle in groupBundles) {
        id altGroups = [groupBundle objectForInfoDictionaryKey:@"ALTAppGroups"];
        if ([altGroups isKindOfClass:NSArray.class]) {
            for (id group in (NSArray *)altGroups) {
                addWithTeamSuffix(group);
            }
        }

        NSData *profileData = [NSData dataWithContentsOfURL:[groupBundle.bundleURL URLByAppendingPathComponent:@"embedded.mobileprovision"]];
        if (profileData.length) {
            NSData *xmlStart = [@"<?xml" dataUsingEncoding:NSUTF8StringEncoding];
            NSData *xmlEnd = [@"</plist>" dataUsingEncoding:NSUTF8StringEncoding];
            NSRange startRange = [profileData rangeOfData:xmlStart options:0 range:NSMakeRange(0, profileData.length)];
            if (startRange.location != NSNotFound) {
                NSRange searchRange = NSMakeRange(startRange.location, profileData.length - startRange.location);
                NSRange endRange = [profileData rangeOfData:xmlEnd options:0 range:searchRange];
                if (endRange.location != NSNotFound) {
                    NSRange plistRange = NSMakeRange(startRange.location, NSMaxRange(endRange) - startRange.location);
                    NSData *plistData = [profileData subdataWithRange:plistRange];
                    id plist = [NSPropertyListSerialization propertyListWithData:plistData options:0 format:nil error:nil];
                    if ([plist isKindOfClass:NSDictionary.class]) {
                        id entitlements = ((NSDictionary *)plist)[@"Entitlements"];
                        id groups = [entitlements isKindOfClass:NSDictionary.class] ? ((NSDictionary *)entitlements)[@"com.apple.security.application-groups"] : nil;
                        if ([groups isKindOfClass:NSArray.class]) {
                            for (id group in (NSArray *)groups) {
                                addWithTeamSuffix(group);
                            }
                        }
                    }
                }
            }
        }
    }

    // The App Groups actually granted to this process.
    CFErrorRef error = NULL;
    void *taskSelf = SecTaskCreateFromSelf(NULL);
    CFTypeRef value = SecTaskCopyValueForEntitlement(taskSelf, CFSTR("com.apple.security.application-groups"), &error);
    CFRelease(taskSelf);
    if (value) {
        NSArray *groups = (__bridge_transfer NSArray *)value;
        if ([groups isKindOfClass:NSArray.class]) {
            for (id group in groups) {
                addWithTeamSuffix(group);
            }
        }
    }

    // A group that worked before.
    addWithTeamSuffix([lcUserDefaults objectForKey:@"LCAppGroupID"]);

    // Expected names, with and without the signer's team id suffix.
    for (NSString *base in @[@"group.com.SideStore.SideStore", @"group.com.rileytestut.AltStore"]) {
        addWithTeamSuffix(base);
    }
    return [candidates copy];
}

+ (NSString *)appGroupID {
    static dispatch_once_t once;
    // Keep the upstream "Unknown" default: callers pass this value to
    // containerURLForSecurityApplicationGroupIdentifier: and containsString:.
    static NSString *appGroupID = @"Unknown";
OBJ

app_group_entitlement_before = <<'OBJ'
        NSArray* appGroups = (__bridge NSArray *)value;
        if(appGroups.count > 0) {
            appGroupID = [appGroups firstObject];
        }
OBJ

app_group_entitlement_after = <<'OBJ'
        NSArray* appGroups = (__bridge NSArray *)value;
        if(appGroups.count > 0 && [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:[appGroups firstObject]]) {
            appGroupID = [appGroups firstObject];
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

patch(APP_GROUP_LOOKUP, 'lcAppGroupCandidates',
      app_group_method_before, app_group_method_after, 'app group candidates helper')
patch(APP_GROUP_LOOKUP, '[self lcAppGroupCandidates]',
      group_list_before, group_list_after, 'app group lookup candidates')
patch(APP_GROUP_LOOKUP, 'containerURLForSecurityApplicationGroupIdentifier:[appGroups firstObject]]',
      app_group_entitlement_before, app_group_entitlement_after, 'app group entitlement fallback guard')
patch(GUEST_FS_HOOK, 'NSString *lcGroupPath = NSUserDefaults.lcAppGroupPath',
      hook_return_before, hook_return_after, 'guest hook without an app group path')
patch(GUEST_FS_HOOK, 'const char *lcHome = getenv',
      hook_home_before, hook_home_after, 'guest hook without LC_HOME_PATH')

# Do not add a fallback folder to +[LCSharedUtils appGroupPath] on its own.
# LCBootstrap.m asks NSFileManager for the group container directly, so the UI
# and the guest launcher would disagree about where shared apps live.

# ------------------------------------------- Shortcuts shared defaults fallback
#
# On launch via Shortcuts (Launch App / livecontainer://), the Launch App
# extension needs shared defaults. If the signed App Group is unavailable at
# runtime, fall back to UserDefaults.standard instead of throwing
# "lcSharedDefaults failed to initialize, because no app group was found".

LAUNCH_INTENT = File.join(lc, 'LaunchAppExtension/LaunchAppIntent.swift')
SHARE_MODEL = File.join(lc, 'ShareExtension/ShareExtensionViewModel.swift')
BOOTSTRAP = File.join(lc, 'LiveContainer/LCBootstrap.m')

launch_defaults_before = <<'SWIFT'
        guard
            let appGroupId = LCSharedUtils.appGroupID(),
            let lcSharedDefaults = UserDefaults(suiteName: appGroupId)
        else {
            throw LaunchAppExtensionError("lcSharedDefaults failed to initialize, because no app group was found. Did you sign LiveContainer correctly?")
        }
SWIFT

launch_defaults_after = <<'SWIFT'
        // Resolve the real signed App Group. If this build has no usable app
        // group at runtime, fall back to UserDefaults.standard so Shortcuts
        // still works instead of failing with "no app group was found".
        let lcSharedDefaults: UserDefaults
        if let appGroupId = LCSharedUtils.appGroupID(),
           appGroupId != "Unknown",
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId) != nil,
           let shared = UserDefaults(suiteName: appGroupId) {
            lcSharedDefaults = shared
        } else {
            lcSharedDefaults = UserDefaults.standard
        }
SWIFT

share_defaults_before = "        sharedDefaults = UserDefaults(suiteName: LCSharedUtils.appGroupID())\n"

share_defaults_after = <<'SWIFT'
        if let group = LCSharedUtils.appGroupID(), group != "Unknown",
           FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil {
            sharedDefaults = UserDefaults(suiteName: group)
        } else {
            sharedDefaults = UserDefaults.standard
        }
SWIFT

bootstrap_defaults_before = <<'OBJ'
+ (instancetype)lcSharedDefaults {
    if(!lcSharedDefaults) {
        lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName: [LCSharedUtils appGroupID]];
    }
    return lcSharedDefaults;
}
OBJ

bootstrap_defaults_after = <<'OBJ'
+ (instancetype)lcSharedDefaults {
    if(!lcSharedDefaults) {
        NSString *lcGroup = [LCSharedUtils appGroupID];
        if(lcGroup.length && ![lcGroup isEqualToString:@"Unknown"] && [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:lcGroup]) {
            lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName:lcGroup];
        }
        if(!lcSharedDefaults) {
            lcSharedDefaults = NSUserDefaults.standardUserDefaults;
        }
    }
    return lcSharedDefaults;
}
OBJ

bootstrap_main_before = "    lcMainBundle = [NSBundle mainBundle];\n    lcUserDefaults = NSUserDefaults.standardUserDefaults;\n    \n    lcSharedDefaults = [[NSUserDefaults alloc] initWithSuiteName: [LCSharedUtils appGroupID]];\n"

bootstrap_main_after = "    lcMainBundle = [NSBundle mainBundle];\n    lcUserDefaults = NSUserDefaults.standardUserDefaults;\n    \n    lcSharedDefaults = [NSUserDefaults lcSharedDefaults];\n"

patch(LAUNCH_INTENT, 'fall back to UserDefaults.standard so Shortcuts',
      launch_defaults_before, launch_defaults_after, 'Launch App shared defaults fallback')
patch(SHARE_MODEL, 'if let group = LCSharedUtils.appGroupID(), group != "Unknown"',
      share_defaults_before, share_defaults_after, 'Share extension shared defaults fallback')
patch(BOOTSTRAP, 'NSString *lcGroup = [LCSharedUtils appGroupID];',
      bootstrap_defaults_before, bootstrap_defaults_after, 'lcSharedDefaults fallback')
patch(BOOTSTRAP, 'lcSharedDefaults = [NSUserDefaults lcSharedDefaults];',
      bootstrap_main_before, bootstrap_main_after, 'LiveContainerMain shared defaults fallback')

# ------------------------------------------------------ built-in SideStore hooks
#
# LiveContainer does not install its app group file hook for SideStore
# (`if(!isSideStore)` in LCBootstrap.m). Without a granted app group, SideStore
# refuses to open its database, and a later save raises an NSException that
# Swift's `try` cannot catch: "no persistent stores ... cannot perform a save".
# The guard turns that save into a logged no-op until the store loads again.

SIDESTORE_HOOKS = File.join(lc, 'SideStoreSupport/SideStoreHooks.m')

save_guard_before = <<'OBJ'
NSURL* SideStoreSource_hook_altStoreSourceURL(id self, SEL cmd) {
OBJ

save_guard_after = <<'OBJ'
@import CoreData;

@implementation NSManagedObjectContext(SideStoreHooks)

- (BOOL)lc_save:(NSError **)error {
    // A context with no persistent store raises an NSPersistentStoreCoordinator
    // exception from save:, even when it has no changes. A child context
    // inherits its coordinator from its parent, so check the whole chain.
    NSPersistentStoreCoordinator *coordinator = self.persistentStoreCoordinator;
    NSManagedObjectContext *context = self;
    while (!coordinator && context.parentContext) {
        context = context.parentContext;
        coordinator = context.persistentStoreCoordinator;
    }
    if (coordinator == nil || coordinator.persistentStores.count == 0) {
        NSLog(@"[SideStoreSupport] Save skipped: SideStore's database has no persistent store.");
        // Treat the save as a no-op. Nothing can be written until the App Group
        // container becomes reachable and the store loads again.
        return YES;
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

    // SideStore opens on its News tab, so put the way back on every tab's
    // navigation bar, not only on My Apps.
    Class tabBarClass = NSClassFromString(@"SideStore.TabBarController") ?: NSClassFromString(@"_TtC9SideStore16TabBarController");
    if (tabBarClass) {
        Method tabViewDidLoad = class_getInstanceMethod(tabBarClass, @selector(viewDidLoad));
        if (tabViewDidLoad) {
            SideStoreTabBarController_orig_viewDidLoad = (void (*)(UITabBarController *, SEL))method_getImplementation(tabViewDidLoad);
            method_setImplementation(tabViewDidLoad, (IMP)SideStoreTabBarController_hook_viewDidLoad);
        }
    }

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

return_button_before = <<'OBJ'
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
void (*SideStoreMyAppsViewController_orig_viewDidload)(UICollectionViewController* self, SEL cmd) = nil;
OBJ

return_button_after = <<'OBJ'
@interface SSReturnToLiveContainerTarget : NSObject
- (void)returnTapped:(id)sender;
@end

@implementation SSReturnToLiveContainerTarget
- (void)returnTapped:(id)sender {
    [LCSharedUtils launchToGuestAppWithClassicMode:0];
}
@end

static UIBarButtonItem *SSReturnToLiveContainerItem(void) {
    static SSReturnToLiveContainerTarget *target = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [SSReturnToLiveContainerTarget new];
    });
    return [[UIBarButtonItem alloc] initWithTitle:@"Return to LiveContainer"
                                            style:UIBarButtonItemStyleDone
                                           target:target
                                           action:@selector(returnTapped:)];
}

static void SSInstallReturnButton(UIViewController *controller) {
    if (!controller) return;
    UINavigationItem *item = controller.navigationItem;
    if ([item.rightBarButtonItem.title isEqualToString:@"Return to LiveContainer"]) {
        return;
    }
    item.rightBarButtonItem = SSReturnToLiveContainerItem();
}

static void (*SideStoreTabBarController_orig_viewDidLoad)(UITabBarController *self, SEL cmd) = nil;
static void SideStoreTabBarController_hook_viewDidLoad(UITabBarController *self, SEL cmd) {
    if (!SideStoreTabBarController_orig_viewDidLoad) return;
    SideStoreTabBarController_orig_viewDidLoad(self, cmd);
    for (UIViewController *controller in self.viewControllers) {
        if ([controller isKindOfClass:UINavigationController.class]) {
            UINavigationController *nav = (UINavigationController *)controller;
            SSInstallReturnButton(nav.viewControllers.firstObject ?: nav.topViewController);
        } else {
            SSInstallReturnButton(controller);
        }
    }
}

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wundeclared-selector"
void (*SideStoreMyAppsViewController_orig_viewDidload)(UICollectionViewController* self, SEL cmd) = nil;
OBJ

my_apps_before = <<'OBJ'
void SideStoreMyAppsViewController_hook_viewDidload(UICollectionViewController* self, SEL cmd) {
    if(!SideStoreMyAppsViewController_orig_viewDidload) return;
    SideStoreMyAppsViewController_orig_viewDidload(self, cmd);
    
    UIImage *escapeImage = [UIImage systemImageNamed:@"escape"];
    UIBarButtonItem *escapeItem = [[UIBarButtonItem alloc] initWithImage:escapeImage
                                                                   style:UIBarButtonItemStylePlain
                                                                  target:self
                                                                  action:@selector(escapeButtonTapped:)];
        
    NSMutableArray* oldToolBarItems = [self.navigationItem.leftBarButtonItems mutableCopy];
    [oldToolBarItems addObject:escapeItem];
    self.navigationItem.leftBarButtonItems = oldToolBarItems;
}

void SideStoreMyAppsViewController_hook_escapeButtonTapped(UICollectionViewController* self, SEL cmd, id target) {
    [LCSharedUtils launchToGuestAppWithClassicMode:0];
}
OBJ

my_apps_after = <<'OBJ'
void SideStoreMyAppsViewController_hook_viewDidload(UICollectionViewController* self, SEL cmd) {
    if(!SideStoreMyAppsViewController_orig_viewDidload) return;
    SideStoreMyAppsViewController_orig_viewDidload(self, cmd);
    SSInstallReturnButton(self);
}

void SideStoreMyAppsViewController_hook_escapeButtonTapped(UICollectionViewController* self, SEL cmd, id target) {
    [LCSharedUtils launchToGuestAppWithClassicMode:0];
}
OBJ

patch(SIDESTORE_HOOKS, 'lc_save:(NSError', save_guard_before, save_guard_after, 'SideStore save guard')
patch(SIDESTORE_HOOKS, 'SSReturnToLiveContainerTarget', return_button_before, return_button_after, 'SideStore return button helpers')
patch(SIDESTORE_HOOKS, 'SSInstallReturnButton(self)', my_apps_before, my_apps_after, 'SideStore My Apps return button')
patch(SIDESTORE_HOOKS, 'ExtraToolsHandoff.plist', install_before, install_after, 'SideStore hook installation')

# ------------------------------------------- Side-by-Side refresh helper
#
# Extra Tools calls this exported C function through dlsym after loading
# SideStoreSupport.framework. It starts SideStore's own Refresh All Apps flow;
# a completion notice carries any error text.

SIDESTORE_SUPPORT_SWIFT = File.join(lc, 'SideStoreSupport/SideStore.swift')

refresh_helper_before = <<'SWIFT'
@available(iOS 17.0, *)
public struct RefreshAllAppsWidgetIntent: AppIntent, ProgressReportingIntent
SWIFT

refresh_helper_after = <<'SWIFT'
/// Extra Tools calls this through dlsym from LiveContainerSwiftUI to start
/// SideStore's Refresh All Apps flow when the Side by Side refresh toggle is on.
@available(iOS 17.0, *)
@_cdecl("extra_tools_refresh_all_apps")
public func extra_tools_refresh_all_apps() {
    Task { @MainActor in
        let progress = Progress(totalUnitCount: 100)
        do {
            try await performIntentRefresh(
                identifier: "RefreshAllIntent",
                mangledTypeName: "9SideStore20RefreshAllAppsIntentV",
                intentProgress: progress
            )
            NotificationCenter.default.post(
                name: Notification.Name("ExtraToolsSideStoreRefreshDidFinish"),
                object: nil,
                userInfo: ["error": ""]
            )
        } catch {
            NotificationCenter.default.post(
                name: Notification.Name("ExtraToolsSideStoreRefreshDidFinish"),
                object: nil,
                userInfo: ["error": error.localizedDescription]
            )
        }
    }
}

@available(iOS 17.0, *)
public struct RefreshAllAppsWidgetIntent: AppIntent, ProgressReportingIntent
SWIFT

patch(SIDESTORE_SUPPORT_SWIFT, 'extra_tools_refresh_all_apps',
      refresh_helper_before, refresh_helper_after,
      'SideStore refresh helper for Side by Side')

# ---------------------------------------------- JIT-less certificate import UI
#
# Put an instant-fix section in the JIT-less diagnose page and in the Settings
# JIT-less section. The section source lives in Sources/ExtraTools/JITLess.

JITLESS_DIAG = File.join(lc, 'LiveContainerSwiftUI/Views/Settings/LCJITLessDiagnoseView.swift')
SETTINGS_VIEW = File.join(lc, 'LiveContainerSwiftUI/Views/Settings/LCSettingsView.swift')

diag_before = <<'SWIFT'
                Section() {
                    HStack {
                        Text("lc.jitlessDiag.certDataFound".loc)
SWIFT

diag_after = <<'SWIFT'
                ExtraToolsJITLessCertificateSection {
                    onAppear()
                }

                Section() {
                    HStack {
                        Text("lc.jitlessDiag.certDataFound".loc)
SWIFT

settings_before = <<'SWIFT'
                    } header: {
                        Text("lc.settings.jitLess".loc)
                    } footer: {
                        Text("lc.settings.jitLessDesc".loc)
                    }
                }
SWIFT

settings_after = <<'SWIFT'
                    } header: {
                        Text("lc.settings.jitLess".loc)
                    } footer: {
                        Text("lc.settings.jitLessDesc".loc)
                    }
                }
                ExtraToolsJITLessCertificateSection {
                    certificateDataFound = LCSharedUtils.certificatePassword() != nil
                }
SWIFT

patch(JITLESS_DIAG, 'ExtraToolsJITLessCertificateSection', diag_before, diag_after, 'JIT-less diagnose certificate fix')
patch(SETTINGS_VIEW, 'ExtraToolsJITLessCertificateSection', settings_before, settings_after, 'Settings JIT-less certificate fix')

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

# iOS reads an AppShortcutsProvider only from the app, so the intents compile
# into the app target. They must not link the framework: the app loads it at
# runtime, and guest apps share the process.
host_ext = File.join(root, 'Sources/ExtraToolsHost')
host_group = project.main_group.find_subpath('ExtraToolsHost', true)
host_group.set_source_tree('SOURCE_ROOT')
host_group.set_path(File.join('..', '..', 'ExtraToolsHost'))

host_sources = Dir.glob(File.join(host_ext, '*.swift')).sort
abort "error: no host sources in #{host_ext}" if host_sources.empty?
host_sources.each do |path|
  relative = File.basename(path)
  ref = host_group.files.find { |f| f.path == relative } || host_group.new_reference(relative)
  next if app_target.source_build_phase.files.any? { |bf| bf.file_ref == ref }

  app_target.add_file_references([ref])
  puts "==> added #{relative} to the app target"
end

# Xcode extracts App Intents metadata only for targets that link AppIntents.
unless app_target.frameworks_build_phase.files.any? { |bf| bf.file_ref&.path.to_s.end_with?('AppIntents.framework') }
  ref = project.frameworks_group.new_reference('System/Library/Frameworks/AppIntents.framework', :sdk_root)
  ref.name = 'AppIntents.framework'
  app_target.frameworks_build_phase.add_file_reference(ref)
  puts '==> linked AppIntents.framework into the app target'
end

# The app's entry point is C. Without this flag a lone Swift file is compiled as
# a script and defines a second `main`.
app_target.build_configurations.each do |config|
  flags = Array(config.build_settings['OTHER_SWIFT_FLAGS'] || '$(inherited)').join(' ')
  flags = "#{flags} -parse-as-library" unless flags.include?('-parse-as-library')
  config.build_settings['OTHER_SWIFT_FLAGS'] = flags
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
