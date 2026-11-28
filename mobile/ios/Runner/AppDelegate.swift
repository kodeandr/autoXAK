import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var sensorStreamManager: SensorStreamManager?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Setup method + event channels for sensors
    let controller = window?.rootViewController as! FlutterViewController

    let methodChannel = FlutterMethodChannel(
      name: "com.autoxak.mobile/sensors",
      binaryMessenger: controller.binaryMessenger
    )
    methodChannel.setMethodCallHandler { [weak self] (call, result) in
      switch call.method {
      case "startRecording":
        self?.startRecording(result)
      case "stopRecording":
        self?.stopRecording(result)
      case "getStatus":
        result([
          "isRecording": self?.sensorStreamManager != nil,
          "timestamp": Int64(Date().timeIntervalSince1970 * 1000)
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let eventChannel = FlutterEventChannel(
      name: "com.autoxak.mobile/sensor_events",
      binaryMessenger: controller.binaryMessenger
    )
    eventChannel.setStreamHandler(SensorEventStreamHandler(appDelegate: self))
  }

  private func startRecording(_ result: @escaping FlutterResult) {
    if sensorStreamManager != nil {
      result(nil)
      return
    }

    // This will be called from StreamHandler's onListen
    result(nil)
  }

  private func stopRecording(_ result: @escaping FlutterResult) {
    sensorStreamManager?.stop()
    sensorStreamManager = nil
    result(nil)
  }

  func createSensorStreamManager(eventSink: @escaping FlutterEventSink) -> SensorStreamManager {
    let manager = SensorStreamManager(eventSink: eventSink)
    self.sensorStreamManager = manager
    manager.start()
    return manager
  }
}

class SensorEventStreamHandler: NSObject, FlutterStreamHandler {
  weak var appDelegate: AppDelegate?

  init(appDelegate: AppDelegate) {
    self.appDelegate = appDelegate
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    appDelegate?.createSensorStreamManager(eventSink: events)
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    appDelegate?.sensorStreamManager?.stop()
    return nil
  }
}

