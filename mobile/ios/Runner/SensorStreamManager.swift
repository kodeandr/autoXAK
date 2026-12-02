import CoreMotion
import CoreLocation
import Flutter

/// iOS Sensor Stream Manager
/// CMMotionManager @ 50 Hz (deviceMotionUpdateInterval = 0.02)
/// CLLocationManager @ 1 Hz with background mode
class SensorStreamManager: NSObject, CLLocationManagerDelegate {
    private let motionManager = CMMotionManager()
    private let locationManager = CLLocationManager()
    private let operationQueue = OperationQueue()

    private var isRecording = false
    var isCurrentlyRecording: Bool { return isRecording }
    private var tripStartWallClockMs: Int64 = 0
    private var lastGpsUpdateMs: Int64 = 0
    private let GPS_INTERVAL_MS: Int64 = 1000

    private var gpsBuffer: [[String: Any?]] = []
    private var motionBuffer: [[String: Any?]] = []
    private var telemetryBuffer: [[String: Any?]] = []

    private let eventSink: FlutterEventSink
    private var flushTimer: Timer?

    init(eventSink: @escaping FlutterEventSink) {
        self.eventSink = eventSink
        super.init()

        operationQueue.qualityOfService = .background
        locationManager.delegate = self

        // Location manager config (from architecture plan)
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.pausesLocationUpdatesAutomatically = false
        if #available(iOS 11.0, *) {
            locationManager.activityType = .automotiveNavigation
        }
    }

    func start() {
        if isRecording { return }
        isRecording = true
        tripStartWallClockMs = Int64(Date().timeIntervalSince1970 * 1000)

        print("[SensorStream] Starting at 50 Hz (IMU) + 1 Hz (GPS)")

        // CMMotionManager @ 50 Hz
        motionManager.deviceMotionUpdateInterval = 0.02  // 1/50
        motionManager.startDeviceMotionUpdates(to: operationQueue) { [weak self] motion, error in
            if let error = error {
                print("[SensorStream] Motion error: \(error)")
                return
            }
            guard let self = self, let motion = motion else { return }
            self.handleMotionUpdate(motion)
        }

        // CLLocationManager
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()

        // Periodic flush every 10 seconds
        flushTimer = Timer.scheduledTimer(withTimeInterval: 10.0, repeats: true) { [weak self] _ in
            self?.flush()
        }
    }

    func stop() {
        if !isRecording { return }
        isRecording = false

        motionManager.stopDeviceMotionUpdates()
        locationManager.stopUpdatingLocation()
        flushTimer?.invalidate()
        flushTimer = nil

        // Final flush
        flush()

        print("[SensorStream] Stopped")
    }

    // MARK: - Motion Handling

    private func handleMotionUpdate(_ motion: CMDeviceMotion) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let eventTimestampMs = Double(now - tripStartWallClockMs)

        // iOS acceleration: convert from g-units to m/s² and negate sign (iOS convention differs)
        // Per architecture plan:
        // let totalGx = -(motion.gravity.x + motion.userAcceleration.x) * 9.80665
        let ax = -(motion.gravity.x + motion.userAcceleration.x) * 9.80665
        let ay = -(motion.gravity.y + motion.userAcceleration.y) * 9.80665
        let az = -(motion.gravity.z + motion.userAcceleration.z) * 9.80665

        // Gyroscope: rad/s -> deg/s
        let rad2deg = 180.0 / Double.pi
        let gx = motion.rotationRate.x * rad2deg
        let gy = motion.rotationRate.y * rad2deg
        let gz = motion.rotationRate.z * rad2deg

        let motionPoint: [String: Any?] = [
            "timestamp_ms": now,
            "event_timestamp_ms": eventTimestampMs,
            "ax": ax,
            "ay": ay,
            "az": az,
            "gx": gx,
            "gy": gy,
            "gz": gz,
            "acceleration_includes_gravity": true,
            "interval_ms": 20.0
        ]

        motionBuffer.append(motionPoint)

        // Check if should flush
        if motionBuffer.count + gpsBuffer.count >= 500 {
            flush()
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard isRecording else { return }

        for location in locations {
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            if now - lastGpsUpdateMs < GPS_INTERVAL_MS { continue }
            lastGpsUpdateMs = now

            print("[SensorStream] GPS: \(location.coordinate.latitude), \(location.coordinate.longitude), accuracy=\(location.horizontalAccuracy)")

            var speedMps: Double? = nil
            var speedSource = "missing"
            if location.speed >= 0 {
                speedMps = location.speed
                speedSource = "gps"
            }

            var altitudeAccuracyM: Double? = nil
            if #available(iOS 15.0, *) {
                if location.verticalAccuracy >= 0 {
                    altitudeAccuracyM = location.verticalAccuracy
                }
            }

            let gpsPoint: [String: Any?] = [
                "timestamp_ms": now,
                "latitude": location.coordinate.latitude,
                "longitude": location.coordinate.longitude,
                "speed_mps": speedMps,
                "accuracy_m": location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil,
                "speed_source": speedSource,
                "altitude_m": location.altitude >= 0 ? location.altitude : nil,
                "altitude_accuracy_m": altitudeAccuracyM,
                "heading_deg": location.course >= 0 ? location.course : nil,
                "speed_accuracy_mps": nil
            ]

            gpsBuffer.append(gpsPoint)

            if gpsBuffer.count + motionBuffer.count >= 500 {
                flush()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("[SensorStream] GPS error: \(error)")
    }

    // MARK: - Buffering

    private func flush() {
        guard !gpsBuffer.isEmpty || !motionBuffer.isEmpty else { return }

        print("[SensorStream] Flushing: \(gpsBuffer.count) GPS, \(motionBuffer.count) motion")

        let event: [String: Any] = [
            "gps": gpsBuffer,
            "motion": motionBuffer,
            "telemetry": telemetryBuffer,
            "batchTimestampMs": Int64(Date().timeIntervalSince1970 * 1000)
        ]

        gpsBuffer.removeAll()
        motionBuffer.removeAll()
        telemetryBuffer.removeAll()

        eventSink(event)
    }
}
