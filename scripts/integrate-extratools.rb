#!/usr/bin/env ruby
# Add Extra Tools to the LiveContainer host target.
#
# This script does three things and stops on the first problem:
#   1. Adds Sources/ExtraTools/**/*.swift to the LiveContainer target.
#   2. Adds the Extra Tools tab to the host tab bar (two exact-match patches).
#   3. Adds Loopback.conf and SideStore.conf to the host Resources.
#
# The patches are exact matches against the pinned LiveContainer commit. If
# upstream text changes, the build fails here instead of producing a broken app.
require 'xcodeproj'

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

# ----------------------------------------------------------------- project edit

project = Xcodeproj::Project.open(proj)
target  = project.targets.find { |t| t.name == 'LiveContainer' }
abort 'error: no LiveContainer target' unless target
abort 'error: no sources build phase' unless target.source_build_phase

group = project.main_group.find_subpath('ExtraTools', true)
group.set_source_tree('SOURCE_ROOT')
group.set_path(File.join('..', '..', 'ExtraTools'))

added = 0
Dir.glob(File.join(ext, '**', '*.swift')).sort.each do |path|
  name = File.basename(path)
  ref  = group.files.find { |f| File.basename(f.path.to_s) == name } || group.new_reference(path)
  next if target.source_build_phase.files.any? { |bf| bf.file_ref == ref }

  target.add_file_references([ref])
  added += 1
end
if added.zero?
  puts '==> Extra Tools sources were already in the target'
else
  puts "==> added #{added} Extra Tools source files"
end

# Build settings that the Extra Tools sources need.
target.build_configurations.each do |config|
  config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.4'
  config.build_settings['SWIFT_VERSION'] = '5.0'
  config.build_settings['SWIFT_STRICT_CONCURRENCY'] = 'minimal'
  config.build_settings['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'x86_64'
end

# Bundle files: Loopback.conf and SideStore.conf are copied into
# LiveContainer/Resources by scripts/build-ipa.sh before this script runs.
resources_group = project.main_group.find_subpath('Resources', true)
resources_group.set_source_tree('<group>')
resources_group.set_path('Resources')

%w[Loopback.conf SideStore.conf].each do |conf|
  path = File.join(lc, 'Resources', conf)
  abort "error: #{path} missing (run scripts/build-ipa.sh)" unless File.exist?(path)
  next if target.resources_build_phase.files.any? { |bf| File.basename(bf.file_ref&.path.to_s) == conf }

  ref = resources_group.new_reference(path)
  target.add_resources([ref])
  puts "==> bundled #{conf}"
end

project.save
puts '==> LiveContainer project updated'
