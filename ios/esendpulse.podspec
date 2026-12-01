Pod::Spec.new do |s|
  s.name             = 'esendpulse'
  s.version          = '0.1.0'
  s.summary          = 'eSend Pulse for Flutter: the native half.'
  s.description      = 'Device context, the sandboxed web view for in-app messages, and notification taps.'
  s.homepage         = 'https://esendpulse.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = 'eSend Pulse'
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.swift'
  s.dependency 'Flutter'
  s.platform         = :ios, '12.0'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
end
