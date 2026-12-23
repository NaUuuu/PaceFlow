import Foundation
import HealthKit
import CoreLocation

enum HealthSyncStatus: Sendable, Equatable {
    case idle
    case unavailable(String)
    case authorized
    case denied(String)
}

@MainActor
final class HealthKitManager {
    private let store = HKHealthStore()

    var isAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    private var shareTypes: Set<HKSampleType> {
        var types: Set<HKSampleType> = [
            HKObjectType.workoutType(),
            HKSeriesType.workoutRoute()
        ]
        if let dist = HKObjectType.quantityType(forIdentifier: .distanceWalkingRunning) {
            types.insert(dist)
        }
        if let energy = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) {
            types.insert(energy)
        }
        return types
    }

    func requestAuthorization() async -> HealthSyncStatus {
        guard isAvailable else {
            return .unavailable("当前设备不支持 Apple 健康")
        }
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: [])
            let workoutAuth = store.authorizationStatus(for: HKObjectType.workoutType())
            if workoutAuth == .sharingAuthorized {
                return .authorized
            } else if workoutAuth == .sharingDenied {
                return .denied("未授予写入「健康」权限，可在系统设置中开启")
            } else {
                return .idle
            }
        } catch {
            return .unavailable("当前签名环境或系统限制了健康写入：\(error.localizedDescription)")
        }
    }

    func currentAuthorizationSummary() -> String {
        guard isAvailable else { return "设备不支持" }
        switch store.authorizationStatus(for: HKObjectType.workoutType()) {
        case .sharingAuthorized: return "已授权写入"
        case .sharingDenied: return "未授权（仅本地保存）"
        case .notDetermined: return "未请求"
        @unknown default: return "未知状态"
        }
    }

    /// Exports a completed run (distance, active duration, calories, and raw WGS-84 GPS route) to Apple Health.
    func saveRun(_ run: RunRecord) async -> Result<Void, Error> {
        guard isAvailable else {
            return .failure(NSError(domain: "PaceFlow.HealthKit", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "当前设备不支持 Apple 健康"
            ]))
        }

        let authStatus = await requestAuthorization()
        switch authStatus {
        case .unavailable(let msg), .denied(let msg):
            return .failure(NSError(domain: "PaceFlow.HealthKit", code: 2, userInfo: [
                NSLocalizedDescriptionKey: msg
            ]))
        case .idle, .authorized:
            break
        }

        let config = HKWorkoutConfiguration()
        config.activityType = .running
        config.locationType = .outdoor

        let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: .local())
        let endDate = max(run.endDate, run.startDate.addingTimeInterval(max(1, run.activeDuration)))

        do {
            try await builder.beginCollection(at: run.startDate)

            var samples: [HKSample] = []
            if let distType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning),
               run.totalDistanceMeters > 0 {
                let distQty = HKQuantity(unit: .meter(), doubleValue: run.totalDistanceMeters)
                samples.append(HKQuantitySample(type: distType, quantity: distQty, start: run.startDate, end: endDate))
            }
            if let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
               run.calories > 0 {
                let kcalQty = HKQuantity(unit: .kilocalorie(), doubleValue: run.calories)
                samples.append(HKQuantitySample(type: energyType, quantity: kcalQty, start: run.startDate, end: endDate))
            }
            if !samples.isEmpty {
                try await addSamples(samples, to: builder)
            }

            try await builder.endCollection(at: endDate)
            guard let workout = try await builder.finishWorkout() else {
                throw NSError(domain: "PaceFlow.HealthKit", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "未能创建健康训练记录"
                ])
            }

            let locations = run.route.map(\.clLocation).sorted { $0.timestamp < $1.timestamp }
            if !locations.isEmpty {
                let routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: .local())
                try await insertRouteData(locations, into: routeBuilder)
                try await finishRoute(routeBuilder, with: workout)
            }

            return .success(())
        } catch {
            return .failure(error)
        }
    }

    private func addSamples(_ samples: [HKSample], to builder: HKWorkoutBuilder) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.add(samples) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: NSError(domain: "PaceFlow.HealthKit", code: 4, userInfo: [
                        NSLocalizedDescriptionKey: "添加健康采样数据失败"
                    ]))
                }
            }
        }
    }

    private func insertRouteData(_ locations: [CLLocation], into builder: HKWorkoutRouteBuilder) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.insertRouteData(locations) { success, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: NSError(domain: "PaceFlow.HealthKit", code: 5, userInfo: [
                        NSLocalizedDescriptionKey: "写入 GPS 路线点失败"
                    ]))
                }
            }
        }
    }

    private func finishRoute(_ builder: HKWorkoutRouteBuilder, with workout: HKWorkout) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            builder.finishRoute(with: workout, metadata: nil) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}
