Pod::Spec.new do |s|
  s.name             = 'EsendPulseNotificationService'
  s.version          = '0.1.0'
  s.summary          = 'Rich eSend Pulse notifications in an iOS notification service extension.'
  s.description      = 'Pictures, buttons, star ratings, replies and delivery receipts, for the extension target. No Flutter inside.'
  s.homepage         = 'https://esendpulse.com'
  s.license          = { :file => '../../LICENSE' }
  s.author           = 'eSend Pulse'
  s.source           = { :path => '.' }
  s.source_files     = '*.swift'
  s.frameworks       = 'UserNotifications'
  s.platform         = :ios, '12.0'
  s.swift_version    = '5.0'
end
