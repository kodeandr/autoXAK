import CoreMotion
import CoreLocation
import Flutter

/// All session state and sample buffers belong to sensorQueue.
class SensorStreamManager: NSObject, CLLocationManagerDelegate {
    private let sensorQueue = DispatchQueue(label: "com.autoxak.mobile.sensorQueue")
    private let motionManager = CMMotionManager()
    private let operationQueue = OperationQueue()
    private var locationManager: CLLocationManager?
    private var flushTimer: DispatchSourceTimer?
    private let eventSink: FlutterEventSink

    private var isRecording = false
    var isCurrentlyRecording: Bool { sensorQueue.sync { isRecording } }
    private var generation: UUID?
    private var currentSessionId = ""
    private var startUptime = 0.0
    private var startWallClockMs: Int64 = 0
    private var lastMotionTimestamp: TimeInterval?
    private var lastGpsUpdateMs: Int64?
    private var gpsBuffer: [[String: Any]] = []
    private var motionBuffer: [[String: Any]] = []

    init(eventSink: @escaping FlutterEventSink) {
        self.eventSink = eventSink
        super.init()
        operationQueue.maxConcurrentOperationCount = 1
        operationQueue.qualityOfService = .background
    }

    func start(sessionId: String) {
        sensorQueue.async { [self] in
            guard !isRecording else { return }
            isRecording = true
            let token = UUID()
            generation = token
            currentSessionId = sessionId
            startUptime = ProcessInfo.processInfo.systemUptime
            startWallClockMs = Int64(Date().timeIntervalSince1970 * 1000)
            lastMotionTimestamp = nil
            lastGpsUpdateMs = nil
            gpsBuffer.removeAll()
            motionBuffer.removeAll()

            motionManager.deviceMotionUpdateInterval = 0.02
            motionManager.startDeviceMotionUpdates(to: operationQueue) { [weak self] motion, _ in
                guard let self = self, let motion = motion else { return }
                self.sensorQueue.async {
                    guard self.isRecording, self.generation == token,
                          motion.timestamp >= self.startUptime else { return }
                    self.handleMotionUpdate(motion)
                }
            }

            // CoreLocation needs a run loop; its delegate forwards samples back to sensorQueue.
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let manager = CLLocationManager()
                manager.delegate = self
                manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
                manager.allowsBackgroundLocationUpdates = true
                manager.showsBackgroundLocationIndicator = true
                manager.pausesLocationUpdatesAutomatically = false
                manager.activityType = .automotiveNavigation
                self.sensorQueue.async {
                    guard self.isRecording, self.generation == token else { return }
                    self.locationManager = manager
                    DispatchQueue.main.async { manager.startUpdatingLocation() }
                }
            }

            let timer = DispatchSource.makeTimerSource(queue: sensorQueue)
            timer.schedule(deadline: .now() + 10, repeating: 10)
            timer.setEventHandler { [weak self] in
                guard let self = self, self.isRecording, self.generation == token else { return }
                self.flush()
            }
            flushTimer = timer
            timer.resume()
        }
    }

    func stop() {
        sensorQueue.async { [self] in
            guard isRecording else { return }
            isRecording = false
            generation = nil
            motionManager.stopDeviceMotionUpdates()
            if let manager = locationManager {
                DispatchQueue.main.async {
                    manager.stopUpdatingLocation()
                    manager.delegate = nil
                }
            }
            locationManager = nil
            flushTimer?.cancel()
            flushTimer = nil
            flush(isFinal: true)
        }
    }

    private func handleMotionUpdate(_ motion: CMDeviceMotion) {
        let elapsedMs = (motion.timestamp - startUptime) * 1000
        let rad2deg = 180.0 / Double.pi
        var point: [String: Any] = [
            "timestamp_ms": startWallClockMs + Int64(elapsedMs),
            "event_timestamp_ms": elapsedMs,
            "ax": -(motion.gravity.x + motion.userAcceleration.x) * 9.80665,
            "ay": -(motion.gravity.y + motion.userAcceleration.y) * 9.80665,
            "az": -(motion.gravity.z + motion.userAcceleration.z) * 9.80665,
            "gx": motion.rotationRate.x * rad2deg,
            "gy": motion.rotationRate.y * rad2deg,
            "gz": motion.rotationRate.z * rad2deg,
            "acceleration_includes_gravity": true
        ]
        if let previous = lastMotionTimestamp {
            guard motion.timestamp > previous else { return }
            point["interval_ms"] = (motion.timestamp - previous) * 1000
        }
        lastMotionTimestamp = motion.timestamp
        motionBuffer.append(point)
        if motionBuffer.count + gpsBuffer.count >= 500 { flush() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        sensorQueue.async { [self] in
            guard isRecording, manager === locationManager else { return }
            for location in locations {
                let timestampMs = Int64(location.timestamp.timeIntervalSince1970 * 1000)
                guard timestampMs >= startWallClockMs else { continue }
                if let previous = lastGpsUpdateMs, timestampMs - previous < 1000 { continue }
                lastGpsUpdateMs = timestampMs
                var point: [String: Any] = [
                    "timestamp_ms": timestampMs,
                    "latitude": location.coordinate.latitude,
                    "longitude": location.coordinate.longitude,
                    "speed_source": location.speed >= 0 ? "gps" : "missing"
                ]
                if location.speed >= 0 { point["speed_mps"] = location.speed }
                if location.horizontalAccuracy >= 0 { point["accuracy_m"] = location.horizontalAccuracy }
                if location.verticalAccuracy >= 0 {
                    point["altitude_m"] = location.altitude
                    point["altitude_accuracy_m"] = location.verticalAccuracy
                }
                if location.course >= 0 { point["heading_deg"] = location.course }
                gpsBuffer.append(point)
                if gpsBuffer.count + motionBuffer.count >= 500 { flush() }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Do not log location payloads or localized errors containing sensitive data.
    }

    private func flush(isFinal: Bool = false) {
        guard isFinal || !gpsBuffer.isEmpty || !motionBuffer.isEmpty else { return }
        let event: [String: Any] = [
            "gps": gpsBuffer,
            "motion": motionBuffer,
            "telemetry": [[String: Any]](),
            "session_id": currentSessionId,
            "is_final": isFinal,
            "batchTimestampMs": Int64(Date().timeIntervalSince1970 * 1000)
        ]
        gpsBuffer.removeAll()
        motionBuffer.removeAll()
        DispatchQueue.main.async { [eventSink] in eventSink(event) }
    }
}
