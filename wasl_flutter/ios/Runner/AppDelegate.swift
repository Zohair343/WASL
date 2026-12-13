import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WaslLegacyStorage") {
      let channel = FlutterMethodChannel(name: "app.wasl/legacy_storage", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        if call.method == "readLegacyStorage" {
          let args = call.arguments as? [String: Any]
          result(LegacyStorage.read(prefix: (args?["prefix"] as? String) ?? ""))
        } else {
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }
}
