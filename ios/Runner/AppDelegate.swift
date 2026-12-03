import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  // Held for the life of the app: the channel handler dies with it.
  private var aacEncoder: AacEncoderChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // The `flycomm/aac` channel has no plugin of its own; borrow a registrar to
    // reach the engine's messenger.
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AacEncoderChannel") {
      aacEncoder = AacEncoderChannel(messenger: registrar.messenger())
    }
  }
}
