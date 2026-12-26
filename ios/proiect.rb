# Reface Dictare.xcodeproj după ce se adaugă sau se scot fișiere: gem install xcodeproj && ruby proiect.rb
require 'xcodeproj'
Dir.chdir(__dir__)
project = Xcodeproj::Project.new('Dictare.xcodeproj')
project.root_object.development_region = 'ro'
project.root_object.known_regions = %w[ro Base]

def fill(target, group, folder)
  Dir.children(folder).sort.each do |name|
    path = File.join(folder, name)
    if File.directory?(path) && File.extname(name).empty?
      fill(target, group.new_group(name, name), path)
    elsif name.end_with?('.swift')
      target.source_build_phase.add_file_reference(group.new_file(name))
    elsif !name.start_with?('.')
      target.resources_build_phase.add_file_reference(group.new_file(name))
    end
  end
end

app = project.new_target(:application, 'Dictare', :ios, '17.0')
tests = project.new_target(:unit_test_bundle, 'Teste', :ios, '17.0')
ui = project.new_target(:ui_test_bundle, 'TesteUI', :ios, '17.0')
{ app => 'Dictare', tests => 'Teste', ui => 'TesteUI' }.each { |t, dir| fill(t, project.new_group(dir, dir), dir) }
[tests, ui].each { |t| t.add_dependency(app) }

package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
package.repositoryURL = 'https://github.com/FluidInference/FluidAudio.git'
package.requirement = { 'kind' => 'exactVersion', 'version' => '0.18.8' }
project.root_object.package_references << package
product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
product.package = package
product.product_name = 'FluidAudio'
app.package_product_dependencies << product
file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
file.product_ref = product
app.frameworks_build_phase.files << file

common = { 'SWIFT_VERSION' => '5.0', 'CODE_SIGN_STYLE' => 'Automatic', 'GENERATE_INFOPLIST_FILE' => 'YES',
           'MARKETING_VERSION' => '1.0', 'CURRENT_PROJECT_VERSION' => '1' }
settings = {
  app => { 'PRODUCT_BUNDLE_IDENTIFIER' => 'ro.dictare.radiologie', 'TARGETED_DEVICE_FAMILY' => '1,2',
           'ASSETCATALOG_COMPILER_APPICON_NAME' => 'AppIcon', 'ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME' => 'Accent',
           'INFOPLIST_KEY_CFBundleDisplayName' => 'Dictare',
           'INFOPLIST_KEY_NSMicrophoneUsageDescription' => 'Microfonul este folosit pentru a scrie raportul în timp ce vorbești.',
           'INFOPLIST_KEY_NSSpeechRecognitionUsageDescription' => 'Dacă alegi serviciul Apple, vocea poate fi trimisă la Apple pentru a fi transformată în text.',
           'INFOPLIST_KEY_ITSAppUsesNonExemptEncryption' => 'NO', 'INFOPLIST_KEY_UILaunchScreen_Generation' => 'YES',
           'INFOPLIST_KEY_UIApplicationSceneManifest_Generation' => 'YES',
           'INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad' => 'UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight',
           'INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone' => 'UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight' },
  tests => { 'PRODUCT_BUNDLE_IDENTIFIER' => 'ro.dictare.radiologie.teste', 'BUNDLE_LOADER' => '$(TEST_HOST)',
             'TEST_HOST' => '$(BUILT_PRODUCTS_DIR)/Dictare.app/Dictare' },
  ui => { 'PRODUCT_BUNDLE_IDENTIFIER' => 'ro.dictare.radiologie.testeui', 'TEST_TARGET_NAME' => 'Dictare' }
}
settings.each { |t, extra| t.build_configurations.each { |c| c.build_settings.merge!(common).merge!(extra) } }
project.save

scheme = Xcodeproj::XCScheme.new
scheme.configure_with_targets(app, tests)
scheme.add_test_target(ui)
scheme.save_as(project.path, 'Dictare', true)
