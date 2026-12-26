import Foundation
import CoreLocation
import CoreMotion
import Observation

enum TrackerState: Equatable {
    case idle
    case running
    case paused
}

@MainActor
@Observable
final class RunTracker {
    // Public observable state
    private(set) var state: TrackerState = .idle
    private(set) var activeDuration: TimeInterval = 0
    private(set) var totalDistanceMeters: Double = 0
    private(set) var currentPaceSecondsPerKm: Double?
    private(set) var currentCadenceSPM: Double?
    private(set) var calories: Double = 0
    private(set) var totalSteps: Int = 0
    private(set) var currentMotionKind: MotionKind = .running
    private(set) var gpsAccuracy: Double?
    private(set) var locationAuthStatus: CLAuthorizationStatus = .notDetermined
    private(set) var route: [RoutePoint] = []
    private(set) var segments: [ActivitySegment] = []
    private(set) var splits: [KilometerSplit] = []
    private(set) var statusBanner: String?

    var averagePaceSecondsPerKm: Double? {
        guard totalDistanceMeters >= 10, activeDuration > 0 else { return nil }
        return activeDuration / (totalDistanceMeters / 1000.0)
    }

    var strideLengthMeters: Double? {
        guard totalSteps > 0, totalDistanceMeters >= 5 else { return nil }
        return totalDistanceMeters / Double(totalSteps)
    }

    var runningDuration: TimeInterval {
        segments.filter { $0.kind == .running }.reduce(0) { $0 + $1.duration }
    }

    var walkingDuration: TimeInterval {
        segments.filter { $0.kind == .walking }.reduce(0) { $0 + $1.duration }
    }

    var stationaryDuration: TimeInterval {
        segments.filter { $0.kind == .stationary }.reduce(0) { $0 + $1.duration }
    }

    var runningDistanceMeters: Double {
        segments.filter { $0.kind == .running }.reduce(0) { $0 + $1.distanceMeters }
    }

    var walkingDistanceMeters: Double {
        segments.filter { $0.kind == .walking }.reduce(0) { $0 + $1.distanceMeters }
    }

    // Dependencies
    private let store: RunStore
    let announcer: VoiceAnnouncer
    let healthKit: HealthKitManager

    // Hardware managers
    private let locationManager = CLLocationManager()
    private let locationProxy = LocationDelegateProxy()
    private let pedometer = CMPedometer()
    private let motionManager = CMMotionActivityManager()

    // Internal session tracking
    private var runStartDate: Date?
    private var resumeTimestamp: Date?
    private var accumulatedDurationBeforeResume: TimeInterval = 0
    private var lastValidLocation: CLLocation?
    private var lastValidGPSDate: Date?
    private var recentSamples: [(date: Date, distanceDelta: Double)] = []

    // Pedometer delta tracking across pause/resume
    private var stepsBeforeCurrentResume: Int = 0
    private var lastPedometerStepsInResume: Int = 0
    private var lastPedometerDistanceInResume: Double = 0

    // Motion kind debouncing
    private var pendingMotionKind: MotionKind?
    private var pendingMotionSince: Date?
    private var lastHardwareMotionDate: Date?
    private var lastMovementDate: Date?

    // Splits & draft autosave
    private var lastAnnouncedKm: Int = 0
    private var lastSplitDistance: Double = 0
    private var lastSplitDuration: TimeInterval = 0
    private var lastDraftSaveDate: Date = .distantPast
    private var tickerTask: Task<Void, Never>?

    init(store: RunStore, announcer: VoiceAnnouncer, healthKit: HealthKitManager) {
        self.store = store
        self.announcer = announcer
        self.healthKit = healthKit
        locationProxy.onLocations = { [weak self] locations in
            Task { @MainActor [weak self] in
                self?.handleLocations(locations)
            }
        }
        locationProxy.onAuthChange = { [weak self] status in
            Task { @MainActor [weak self] in
                self?.locationAuthStatus = status
                if status == .denied || status == .restricted {
                    self?.statusBanner = "定位权限未开启，请前往系统设置允许定位以记录路线"
                }
            }
        }
        locationManager.delegate = locationProxy
        locationManager.activityType = .fitness
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        locationAuthStatus = locationManager.authorizationStatus
    }

    func requestPermissionsIfNeeded() {
        let status = locationManager.authorizationStatus
        locationAuthStatus = status
        if status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        } else if status == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
        }
    }

    func startRun() {
        guard state == .idle else { return }
        requestPermissionsIfNeeded()

        let now = Date()
        runStartDate = now
        resumeTimestamp = now
        accumulatedDurationBeforeResume = 0
        activeDuration = 0
        totalDistanceMeters = 0
        currentPaceSecondsPerKm = nil
        currentCadenceSPM = nil
        calories = 0
        totalSteps = 0
        stepsBeforeCurrentResume = 0
        lastPedometerStepsInResume = 0
        lastPedometerDistanceInResume = 0
        currentMotionKind = .running
        pendingMotionKind = nil
        pendingMotionSince = nil
        lastHardwareMotionDate = nil
        lastMovementDate = now
        lastValidLocation = nil
        lastValidGPSDate = nil
        recentSamples = []
        route = []
        segments = [ActivitySegment(kind: .running, startTime: now, endTime: now, distanceMeters: 0, steps: 0)]
        splits = []
        lastAnnouncedKm = 0
        lastSplitDistance = 0
        lastSplitDuration = 0
        statusBanner = nil
        state = .running

        startSensors(from: now)
        startTicker()
        persistDraftIfNeeded(force: true)
    }

    func pauseRun() {
        guard state == .running else { return }
        let now = Date()
        updateElapsedDuration(now: now)
        accumulatedDurationBeforeResume = activeDuration
        resumeTimestamp = nil
        stepsBeforeCurrentResume = totalSteps
        lastPedometerStepsInResume = 0
        lastPedometerDistanceInResume = 0
        lastValidLocation = nil
        currentPaceSecondsPerKm = nil
        state = .paused

        if !segments.isEmpty {
            segments[segments.count - 1].endTime = now
        }

        stopSensors()
        stopTicker()
        persistDraftIfNeeded(force: true)
    }

    func resumeRun() {
        guard state == .paused else { return }
        let now = Date()
        resumeTimestamp = now
        lastValidLocation = nil
        lastMovementDate = now
        lastPedometerStepsInResume = 0
        lastPedometerDistanceInResume = 0
        segments.append(ActivitySegment(kind: currentMotionKind, startTime: now, endTime: now, distanceMeters: 0, steps: 0))
        state = .running

        startSensors(from: now)
        startTicker()
        persistDraftIfNeeded(force: true)
    }

    func finishRun() async -> RunRecord? {
        guard state != .idle else { return nil }
        let now = Date()
        if state == .running {
            updateElapsedDuration(now: now)
            if !segments.isEmpty {
                segments[segments.count - 1].endTime = now
            }
        }
        stopSensors()
        stopTicker()
        announcer.stop()

        let startDate = runStartDate ?? now
        let shouldSave = activeDuration >= 5 || totalDistanceMeters >= 10
        var savedRecord: RunRecord?

        if shouldSave {
            var record = RunRecord(
                startDate: startDate,
                endDate: now,
                activeDuration: activeDuration,
                totalDistanceMeters: totalDistanceMeters,
                calories: calories,
                steps: totalSteps,
                route: route,
                segments: segments.filter { $0.duration >= 1 || $0.distanceMeters >= 1 },
                splits: splits,
                syncedToHealthKit: false
            )
            store.addRun(record)

            if store.settings.autoSyncHealthKit {
                let result = await healthKit.saveRun(record)
                if case .success = result {
                    record.syncedToHealthKit = true
                    store.updateRun(record)
                } else if case .failure(let err) = result {
                    statusBanner = "已保存本地（健康同步跳过：\(err.localizedDescription)）"
                }
            }
            savedRecord = record
        }

        store.clearDraft()
        resetLiveState()
        return savedRecord
    }

    func discardRun() {
        stopSensors()
        stopTicker()
        announcer.stop()
        store.clearDraft()
        resetLiveState()
    }

    func persistDraftIfNeeded(force: Bool = false) {
        guard state != .idle, let start = runStartDate else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastDraftSaveDate) >= 10 else { return }
        lastDraftSaveDate = now
        let draft = ActiveRunDraft(
            startDate: start,
            lastUpdated: now,
            activeDuration: activeDuration,
            totalDistanceMeters: totalDistanceMeters,
            calories: calories,
            steps: totalSteps,
            route: route,
            segments: segments,
            splits: splits,
            lastAnnouncedKm: lastAnnouncedKm,
            lastSplitDistance: lastSplitDistance,
            lastSplitDuration: lastSplitDuration
        )
        store.saveDraft(draft)
    }

    private func resetLiveState() {
        state = .idle
        runStartDate = nil
        resumeTimestamp = nil
        accumulatedDurationBeforeResume = 0
        activeDuration = 0
        totalDistanceMeters = 0
        currentPaceSecondsPerKm = nil
        currentCadenceSPM = nil
        calories = 0
        totalSteps = 0
        stepsBeforeCurrentResume = 0
        lastPedometerStepsInResume = 0
        lastPedometerDistanceInResume = 0
        currentMotionKind = .running
        pendingMotionKind = nil
        pendingMotionSince = nil
        lastHardwareMotionDate = nil
        lastMovementDate = nil
        lastValidLocation = nil
        lastValidGPSDate = nil
        recentSamples = []
        route = []
        segments = []
        splits = []
        lastAnnouncedKm = 0
        lastSplitDistance = 0
        lastSplitDuration = 0
    }

    private func startSensors(from startDate: Date) {
        let auth = locationManager.authorizationStatus
        locationAuthStatus = auth
        if auth == .authorizedAlways || auth == .authorizedWhenInUse {
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.showsBackgroundLocationIndicator = true
        }
        locationManager.startUpdatingLocation()

        if CMPedometer.isStepCountingAvailable() {
            pedometer.startUpdates(from: startDate) { [weak self] data, _ in
                guard let data else { return }
                let steps = data.numberOfSteps.intValue
                let cadence = data.currentCadence?.doubleValue
                let pedDist = data.distance?.doubleValue
                Task { @MainActor [weak self] in
                    self?.handlePedometer(steps: steps, cadencePerSec: cadence, pedometerDistance: pedDist)
                }
            }
        }

        if CMMotionActivityManager.isActivityAvailable() {
            motionManager.startActivityUpdates(to: .main) { [weak self] activity in
                guard let activity else { return }
                let isRun = activity.running
                let isWalk = activity.walking
                let isStationary = activity.stationary
                let lowConf = activity.confidence == .low
                Task { @MainActor [weak self] in
                    self?.handleMotionActivity(
                        isRunning: isRun,
                        isWalking: isWalk,
                        isStationary: isStationary,
                        isLowConfidence: lowConf
                    )
                }
            }
        }
    }

    private func stopSensors() {
        locationManager.stopUpdatingLocation()
        locationManager.allowsBackgroundLocationUpdates = false
        pedometer.stopUpdates()
        motionManager.stopActivityUpdates()
    }

    private func startTicker() {
        stopTicker()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.state == .running else { break }
                let now = Date()
                self.updateElapsedDuration(now: now)
                if !self.segments.isEmpty {
                    self.segments[self.segments.count - 1].endTime = now
                }
                self.checkStationaryInactivity(now: now)
                self.refreshRollingPace(now: now)
                self.persistDraftIfNeeded()
            }
        }
    }

    private func stopTicker() {
        tickerTask?.cancel()
        tickerTask = nil
    }

    private func updateElapsedDuration(now: Date) {
        guard let resume = resumeTimestamp else { return }
        activeDuration = accumulatedDurationBeforeResume + max(0, now.timeIntervalSince(resume))
    }

    private func handleLocations(_ locations: [CLLocation]) {
        guard state == .running else { return }
        for loc in locations {
            guard loc.horizontalAccuracy >= 0 else { continue }
            gpsAccuracy = loc.horizontalAccuracy

            // Standard maturity filter: discard poor accuracy or stale cached points
            guard loc.horizontalAccuracy <= 25 else { continue }
            guard abs(loc.timestamp.timeIntervalSinceNow) <= 10 else { continue }

            lastValidGPSDate = loc.timestamp

            guard let prev = lastValidLocation else {
                lastValidLocation = loc
                appendRoutePoint(loc)
                continue
            }

            let dt = loc.timestamp.timeIntervalSince(prev.timestamp)
            guard dt >= 0.3 else { continue }

            let delta = loc.distance(from: prev)
            let impliedSpeed = delta / dt

            // Reject impossible GPS teleport spikes (> 12 m/s ~ 43 km/h)
            guard impliedSpeed <= 12.0 else { continue }

            // Suppress stationary jitter (< 1.5m while nearly still)
            let reportedSpeed = loc.speed >= 0 ? loc.speed : impliedSpeed
            if delta < 1.5 && reportedSpeed < 0.45 {
                evaluateFallbackMotionKind(speed: reportedSpeed)
                continue
            }

            lastValidLocation = loc
            lastMovementDate = loc.timestamp
            accumulateDistance(delta, at: loc.timestamp)
            appendRoutePoint(loc)
            evaluateFallbackMotionKind(speed: reportedSpeed)
        }
    }

    private func appendRoutePoint(_ loc: CLLocation) {
        let point = RoutePoint(
            latitude: loc.coordinate.latitude,
            longitude: loc.coordinate.longitude,
            altitude: loc.altitude,
            timestamp: loc.timestamp,
            speed: max(0, loc.speed),
            horizontalAccuracy: loc.horizontalAccuracy,
            motionKind: currentMotionKind
        )
        route.append(point)
    }

    private func handlePedometer(steps: Int, cadencePerSec: Double?, pedometerDistance: Double?) {
        guard state == .running else { return }
        let stepDelta = max(0, steps - lastPedometerStepsInResume)
        lastPedometerStepsInResume = steps
        totalSteps = stepsBeforeCurrentResume + steps

        if !segments.isEmpty {
            segments[segments.count - 1].steps += stepDelta
        }

        if stepDelta >= 2 {
            lastMovementDate = Date()
        }

        if let cadencePerSec, cadencePerSec > 0 {
            currentCadenceSPM = cadencePerSec * 60.0
            if currentMotionKind == .stationary {
                let spm = cadencePerSec * 60.0
                proposeMotionKind(spm >= 148 ? .running : .walking)
            }
        }

        // Weak-GPS / tunnel fallback: if no accurate GPS fix for > 8s, fuse pedometer distance delta
        if let pedDist = pedometerDistance {
            let pedDelta = max(0, pedDist - lastPedometerDistanceInResume)
            lastPedometerDistanceInResume = pedDist
            let gpsStale = lastValidGPSDate.map { Date().timeIntervalSince($0) > 8.0 } ?? true
            if gpsStale && pedDelta > 0 && pedDelta < 40 {
                accumulateDistance(pedDelta, at: Date())
            }
        }
    }

    private func handleMotionActivity(isRunning: Bool, isWalking: Bool, isStationary: Bool, isLowConfidence: Bool) {
        guard state == .running, !isLowConfidence else { return }
        if isRunning {
            lastHardwareMotionDate = Date()
            proposeMotionKind(.running)
        } else if isWalking {
            lastHardwareMotionDate = Date()
            proposeMotionKind(.walking)
        } else if isStationary {
            lastHardwareMotionDate = Date()
            proposeMotionKind(.stationary)
        }
    }

    private func checkStationaryInactivity(now: Date) {
        let idleSince = lastMovementDate ?? resumeTimestamp ?? now
        if now.timeIntervalSince(idleSince) >= 5.0 {
            currentCadenceSPM = nil
            currentPaceSecondsPerKm = nil
            proposeMotionKind(.stationary)
        }
    }

    private func evaluateFallbackMotionKind(speed: Double) {
        // Only use speed/cadence heuristic if hardware motion coprocessor hasn't reported recently
        if let hwDate = lastHardwareMotionDate, Date().timeIntervalSince(hwDate) < 10 {
            return
        }
        let cadence = currentCadenceSPM ?? 0
        if speed >= 2.25 || cadence >= 148 {
            proposeMotionKind(.running)
        } else if speed >= 0.45 && speed < 2.15 && cadence < 145 {
            proposeMotionKind(.walking)
        } else if speed < 0.35 && cadence < 30 {
            proposeMotionKind(.stationary)
        }
    }

    private func proposeMotionKind(_ proposed: MotionKind) {
        let now = Date()
        if proposed == currentMotionKind {
            pendingMotionKind = nil
            pendingMotionSince = nil
            return
        }
        if pendingMotionKind != proposed {
            pendingMotionKind = proposed
            pendingMotionSince = now
            return
        }
        // Debounce: 3s to confirm stationary/run/walk, 2s to resume moving from stationary
        let requiredDelay: TimeInterval = (currentMotionKind == .stationary && proposed != .stationary) ? 2.0 : 3.0
        if let since = pendingMotionSince, now.timeIntervalSince(since) >= requiredDelay {
            if !segments.isEmpty {
                segments[segments.count - 1].endTime = now
            }
            currentMotionKind = proposed
            segments.append(ActivitySegment(kind: proposed, startTime: now, endTime: now, distanceMeters: 0, steps: 0))
            pendingMotionKind = nil
            pendingMotionSince = nil
        }
    }

    private func accumulateDistance(_ deltaMeters: Double, at timestamp: Date) {
        guard deltaMeters > 0 else { return }
        totalDistanceMeters += deltaMeters

        let deltaKm = deltaMeters / 1000.0
        let kcalFactor: Double
        switch currentMotionKind {
        case .running: kcalFactor = 1.036
        case .walking: kcalFactor = 0.75
        case .stationary: kcalFactor = 0.0
        }
        calories += deltaKm * store.settings.bodyWeightKg * kcalFactor

        if !segments.isEmpty {
            segments[segments.count - 1].distanceMeters += deltaMeters
            segments[segments.count - 1].endTime = timestamp
        }

        recentSamples.append((date: timestamp, distanceDelta: deltaMeters))
        refreshRollingPace(now: timestamp)
        checkKilometerSplit()
    }

    private func refreshRollingPace(now: Date) {
        let window: TimeInterval = 15
        recentSamples.removeAll { now.timeIntervalSince($0.date) > window }
        let dist = recentSamples.reduce(0) { $0 + $1.distanceDelta }
        guard dist >= 10, let firstDate = recentSamples.first?.date else {
            if recentSamples.isEmpty {
                currentPaceSecondsPerKm = nil
            }
            return
        }
        let span = max(3.0, now.timeIntervalSince(firstDate))
        let speed = dist / span
        currentPaceSecondsPerKm = speed > 0.3 ? (1000.0 / speed) : nil
    }

    private func checkKilometerSplit() {
        let completedKm = Int(totalDistanceMeters / 1000.0)
        guard completedKm > lastAnnouncedKm else { return }

        let now = Date()
        updateElapsedDuration(now: now)

        for km in (lastAnnouncedKm + 1)...completedKm {
            let splitDist = max(1, totalDistanceMeters - lastSplitDistance)
            let splitDur = max(1, activeDuration - lastSplitDuration)
            let split = KilometerSplit(
                kilometer: km,
                splitDuration: splitDur,
                cumulativeDuration: activeDuration,
                distanceMeters: splitDist
            )
            splits.append(split)
            lastSplitDistance = totalDistanceMeters
            lastSplitDuration = activeDuration
            lastAnnouncedKm = km

            if store.settings.voiceEnabled && km == completedKm {
                announcer.announceKilometer(
                    km: km,
                    splitPace: split.paceSecondsPerKm,
                    totalDuration: activeDuration,
                    volume: store.settings.voiceVolume
                )
            }
        }
        persistDraftIfNeeded(force: true)
    }
}

private final class LocationDelegateProxy: NSObject, CLLocationManagerDelegate {
    var onLocations: (([CLLocation]) -> Void)?
    var onAuthChange: ((CLAuthorizationStatus) -> Void)?

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        onLocations?(locations)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onAuthChange?(manager.authorizationStatus)
    }
}
