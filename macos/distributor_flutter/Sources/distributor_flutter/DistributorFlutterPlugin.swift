import Cocoa
import FlutterMacOS
#if canImport(distributor_flutter_startup)
import distributor_flutter_startup
#endif

public class DistributorFlutterPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    distributor_flutter_startup_keepalive()
    _ = registrar
  }
}
