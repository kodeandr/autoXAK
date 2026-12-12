import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var sensorStreamManager: SensorStreamManager?
  private var pendingStart = false

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // Use engineBridge.applicationRegistrar.messenger() — safe, no force-unwrap
    let messenger = engineBridge.applicationRegistrar.messenger()

    let methodChannel = FlutterMethodChannel(
      name: "com.autoxak.mobile/sensors",
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] (call, result) in
      switch call.method {
      case "startRecording":
        self?.pendingStart = true
        // SensorStreamManager is created when onListen fires;
        // if already listening, start it immediately.
        if let manager = self?.sensorStreamManager {
          manager.start()
        }
        result(nil)
      case "stopRecording":
        self?.pendingStart = false
        self?.sensorStreamManager?.stop()
        // Keep the manager so the stream stays open;
        // a new start() re-arms it cleanly.
        result(nil)
      case "getStatus":
        result([
          "isRecording": self?.sensorStreamManager?.isCurrentlyRecording ?? false,
          "timestamp": Int64(Date().timeIntervalSince1970 * 1000)
        ])
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let eventChannel = FlutterEventChannel(
      name: "com.autoxak.mobile/sensor_events",
      binaryMessenger: messenger
    )
    eventChannel.setStreamHandler(SensorEventStreamHandler(appDelegate: self))
  }

  func createSensorStreamManager(eventSink: @escaping FlutterEventSink) -> SensorStreamManager {
    // If a previous manager exists, stop it cleanly before replacing
    sensorStreamManager?.stop()

    let manager = SensorStreamManager(eventSink: { [weak self] event in
      // Always dispatch eventSink calls onto the main thread
      DispatchQueue.main.async {
        eventSink(event)
      }
    })
    self.sensorStreamManager = manager

    // If startRecording was already called before onListen fired, start immediately
    if pendingStart {
      manager.start()
    }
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
