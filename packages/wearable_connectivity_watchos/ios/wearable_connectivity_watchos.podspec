Pod::Spec.new do |s|
  s.name             = 'wearable_connectivity_watchos'
  s.version          = '0.2.0'
  s.summary          = 'iOS (Apple Watch) implementation of wearable_connectivity.'
  s.description      = 'WatchConnectivity for the wearable_connectivity Flutter plugin.'
  s.homepage         = 'https://github.com/Codivo-GmbH/wearable_connectivity'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Codivo GmbH' => 'https://github.com/Codivo-GmbH' }
  s.source           = { :path => '.' }
  s.source_files     = 'wearable_connectivity_watchos/Sources/wearable_connectivity_watchos/**/*.swift'
  s.resource_bundles = { 'wearable_connectivity_watchos_privacy' => ['wearable_connectivity_watchos/Sources/wearable_connectivity_watchos/PrivacyInfo.xcprivacy'] }
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
