import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var badgeChannel: FlutterMethodChannel?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "LittleLawAppBadge") {
      let channel = FlutterMethodChannel(
        name: "dev.littlelaw/app_badge",
        binaryMessenger: registrar.messenger()
      )
      badgeChannel = channel
      channel.setMethodCallHandler { call, result in
        guard call.method == "setBadgeCount", let count = call.arguments as? Int else {
          result(FlutterMethodNotImplemented)
          return
        }
        let center = UNUserNotificationCenter.current()
        if #available(iOS 16.0, *) {
          center.requestAuthorization(options: [.badge]) { _, _ in
            center.setBadgeCount(count) { error in
              if let error = error {
                result(FlutterError(code: "badge", message: error.localizedDescription, details: nil))
              } else {
                result(nil)
              }
            }
          }
        } else {
          UIApplication.shared.applicationIconBadgeNumber = count
          result(nil)
        }
      }
    }
  }
}
