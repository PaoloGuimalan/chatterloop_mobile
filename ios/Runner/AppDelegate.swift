import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    UNUserNotificationCenter.current().delegate = self
    if let registrar = registrar(forPlugin: "ChatterloopCalendar") {
      let channel = FlutterMethodChannel(name: "chatterloop/calendar", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "deviceTimeZone" else {
          result(FlutterMethodNotImplemented)
          return
        }
        result(TimeZone.autoupdatingCurrent.identifier)
      }
    }
    if let registrar = registrar(forPlugin: "ChatterloopMapDisplay") {
      let channel = FlutterMethodChannel(name: "chatterloop/map_display", binaryMessenger: registrar.messenger())
      channel.setMethodCallHandler { call, result in
        guard call.method == "keepScreenOn", let keepOn = call.arguments as? Bool else {
          result(FlutterMethodNotImplemented)
          return
        }
        UIApplication.shared.isIdleTimerDisabled = keepOn
        result(nil)
      }
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}
