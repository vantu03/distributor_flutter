Pod::Spec.new do |s|
  s.name             = 'velopack_desktop'
  s.version          = '0.2.0'
  s.summary          = 'Flutter desktop plugin for official Velopack C API (automatic pre-main startup hook).'
  s.homepage         = 'https://github.com/velopack/velopack'
  s.license          = { :type => 'MIT' }
  s.author           = { 'MiniCut' => 'noreply@example.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'velopack_desktop/Sources/velopack_desktop/**/*', 'velopack_desktop/Sources/velopack_desktop_startup/**/*'
  s.public_header_files = 'velopack_desktop/Sources/velopack_desktop_startup/include/velopack_desktop_startup.h'
  s.dependency 'FlutterMacOS'
  s.platform = :osx, '12.0'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'HEADER_SEARCH_PATHS' => '"$(PODS_TARGET_SRCROOT)/velopack_desktop/Sources/velopack_desktop_startup/include"'
  }
  s.swift_version = '5.0'
end

