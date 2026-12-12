platform :ios, '26.0'

project 'QB.xcodeproj'

target 'QB' do
  use_frameworks!
  # VLC: the phase-2 player for every format (MKV, AVI, TS, HLS…). Added now so the build never changes later.
  pod 'MobileVLCKit', '~> 3.7.5'

  # Audit 11: the app's unit tests see the same module paths (they run inside the app, no second VLC copy).
  target 'QBTests' do
    inherit! :search_paths
  end
end

post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '26.0'
      c.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
    end
  end
end
