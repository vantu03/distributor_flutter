Pod::Spec.new do |s|
  s.name             = 'distributor_flutter'
  s.version          = '0.3.0'
  s.summary          = 'Flutter desktop distribution and auto-update plugin powered by official Velopack C API.'
  s.homepage         = 'https://github.com/vantu03/distributor_flutter'
  s.license          = { :type => 'MIT' }
  s.author           = { 'MiniCut' => 'noreply@example.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'distributor_flutter/Sources/distributor_flutter/**/*', 'distributor_flutter/Sources/distributor_flutter_startup/**/*'
  s.public_header_files = 'distributor_flutter/Sources/distributor_flutter_startup/include/distributor_flutter_startup.h'
  s.dependency 'FlutterMacOS'
  s.platform = :osx, '12.0'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'HEADER_SEARCH_PATHS' => '"$(PODS_TARGET_SRCROOT)/distributor_flutter/Sources/distributor_flutter_startup/include"'
  }
  s.swift_version = '5.0'
end
