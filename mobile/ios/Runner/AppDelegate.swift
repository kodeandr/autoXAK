import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var sensorStreamManager: SensorStreamManager?
  private var pendingStart = false
  private var pendingSessionId: String?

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
        guard let self = self,
              let sessionId = (call.arguments as? [String: Any])?["sessionId"] as? String,
              !sessionId.isEmpty else {
          result(FlutterError(code: "invalid_session", message: "sessionId required", details: nil))
          return
        }
        self.pendingSessionId = sessionId
        self.pendingStart = true
        // SensorStreamManager is created when onListen fires;
        // if already listening, start it immediately.
        if let manager = self.sensorStreamManager {
          manager.start(sessionId: sessionId)
        }
        result(nil)
      case "stopRecording":
        self?.pendingStart = false
        self?.pendingSessionId = nil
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

    let manager = SensorStreamManager(eventSink: eventSink)
    self.sensorStreamManager = manager

    // If startRecording was already called before onListen fired, start immediately
    if pendingStart, let sessionId = pendingSessionId {
      manager.start(sessionId: sessionId)
    }
    return manager
  }

  func cancelSensorStream() {
    pendingStart = false
    pendingSessionId = nil
    sensorStreamManager?.stop()
    sensorStreamManager = nil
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
    appDelegate?.cancelSensorStream()
    return nil
  }
}
