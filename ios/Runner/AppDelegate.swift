import Flutter
import UIKit

// Ciclo de vida UIScene (obligatorio al compilar con el SDK de iOS 27 / Xcode 27:
// sin él la app no arranca). La ventana la crea FlutterSceneDelegate (Info.plist →
// UIApplicationSceneManifest), así que plugins y canales se registran cuando el
// motor implícito está listo, no con window?.rootViewController.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var screenGuard: FlutterMethodChannel?
  private var screenshotObserver: NSObjectProtocol?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "cofradeo/screen_guard",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    screenGuard = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "protect":
        self?.startWatchingScreenshots()
        result(nil)
      case "unprotect":
        self?.stopWatchingScreenshots()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func startWatchingScreenshots() {
    guard screenshotObserver == nil else { return }
    screenshotObserver = NotificationCenter.default.addObserver(
      forName: UIApplication.userDidTakeScreenshotNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.screenGuard?.invokeMethod("screenshot", arguments: nil)
    }
  }

  private func stopWatchingScreenshots() {
    if let screenshotObserver {
      NotificationCenter.default.removeObserver(screenshotObserver)
      self.screenshotObserver = nil
    }
  }
}
