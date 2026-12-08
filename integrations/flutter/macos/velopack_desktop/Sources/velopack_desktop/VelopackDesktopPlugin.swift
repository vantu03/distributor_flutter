import Cocoa
import FlutterMacOS
#if canImport(velopack_desktop_startup)
import velopack_desktop_startup
#endif

public class VelopackDesktopPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    velopack_desktop_startup_keepalive()
    _ = registrar
  }
}
