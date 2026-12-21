#!/usr/bin/env ruby
# Add the stripped SideInstaller sources to the LiveContainer host target, and
# link the SideInstaller Rust core. Run on macOS with the xcodeproj gem.
#
# Fails fast: any missing file or target stops the build.
require 'xcodeproj'

root = File.expand_path('..', __dir__)
lc   = File.join(root, 'Sources/LiveContainer/Upstream')
si   = File.join(root, 'Sources/SideInstaller/Upstream')
proj = File.join(lc, 'LiveContainer.xcodeproj')
ffi  = File.join(si, 'SideInstallerFFI.xcframework')

abort "error: #{proj} not found" unless Dir.exist?(proj)
abort "error: #{ffi} not found (run build-rust.sh first)" unless Dir.exist?(ffi)

project = Xcodeproj::Project.open(proj)
target = project.targets.find { |t| t.name == 'LiveContainer' }
abort 'error: no LiveContainer target' unless target
abort 'error: no sources build phase' unless target.source_build_phase

group = project.main_group.find_subpath('SideInstaller', true)
group.set_source_tree('SOURCE_ROOT')
group.set_path(File.join('..', '..', 'SideInstaller', 'Upstream', 'ios-app'))

added = 0

# 1. SideInstaller Swift sources (stripped tree).
Dir.glob(File.join(si, 'ios-app', '*.swift')).sort.each do |path|
  ref = group.files.find { |f| f.path == File.basename(path) } ||
        group.new_reference(path)
  next if target.source_build_phase.files.any? { |bf| bf.file_ref == ref }

  target.add_file_references([ref])
  added += 1
end

# 2. The app's launch entry point moves to the host, so SideInstallerApp.swift
#    must not define a second @main.
main_file = target.source_build_phase.files.find do |bf|
  bf.file_ref && File.basename(bf.file_ref.path.to_s) == 'SideInstallerApp.swift'
end
if main_file
  main_file.remove_from_project
  puts '==> excluded SideInstallerApp.swift (the host owns @main)'
end

# 3. Asset catalogs (tool tile images, app identity).
Dir.glob(File.join(si, 'ios-app', '*.xcassets')).each do |catalog|
  ref = group.new_reference(catalog)
  target.add_resources([ref])
end

# 4. Rust core: link SideInstallerFFI.xcframework, embed nothing (static lib).
unless target.frameworks_build_phase.files.any? { |bf| bf.file_ref&.path.to_s.include?('SideInstallerFFI') }
  ref = project.frameworks_group.new_file(ffi)
  target.frameworks_build_phase.add_file_reference(ref)
  puts '==> linked SideInstallerFFI.xcframework'
end

# 5. Build settings the module needs.
target.build_configurations.each do |config|
  config.build_settings['OTHER_LDFLAGS'] ||= ['$(inherited)']
  config.build_settings['OTHER_LDFLAGS'] << '-lc++' unless config.build_settings['OTHER_LDFLAGS'].include?('-lc++')
  config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '17.4'
  config.build_settings['SWIFT_VERSION'] = '5.0'
  config.build_settings['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'x86_64'
end

# 6. Loopback.conf and SideStore.conf go into the bundle.
resources = project.main_group.find_subpath('LiveContainer', true)
%w[Loopback.conf SideStore.conf].each do |conf|
  path = File.join(lc, 'LiveContainer', 'Resources', conf)
  abort "error: #{path} missing" unless File.exist?(path)
  next if target.resources_build_phase.files.any? { |bf| File.basename(bf.file_ref&.path.to_s) == conf }

  ref = resources.new_reference(path)
  target.add_resources([ref])
end

project.save
puts "==> Added #{added} SideInstaller source files to the LiveContainer target"
