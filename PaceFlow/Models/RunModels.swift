import Foundation
import CoreLocation

enum MotionKind: String, Codable, Sendable, CaseIterable {
    case running
    case walking
    case stationary

    var title: String {
        switch self {
        case .running: return "跑步"
        case .walking: return "走路"
        case .stationary: return "停留"
        }
    }

    var symbol: String {
        switch self {
        case .running: return "figure.run"
        case .walking: return "figure.walk"
        case .stationary: return "figure.stand"
        }
    }
}

struct RoutePoint: Codable, Sendable, Hashable {
    let latitude: Double
    let longitude: Double
    let altitude: Double
    let timestamp: Date
    let speed: Double
    let horizontalAccuracy: Double
    let motionKind: MotionKind

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var clLocation: CLLocation {
        CLLocation(
            coordinate: coordinate,
            altitude: altitude,
            horizontalAccuracy: horizontalAccuracy,
            verticalAccuracy: -1,
            course: -1,
            speed: max(0, speed),
            timestamp: timestamp
        )
    }
}

struct ActivitySegment: Codable, Sendable, Identifiable, Hashable {
    var id: UUID = UUID()
    var kind: MotionKind
    var startTime: Date
    var endTime: Date
    var distanceMeters: Double
    var steps: Int

    var duration: TimeInterval {
        max(0, endTime.timeIntervalSince(startTime))
    }

    var paceSecondsPerKm: Double? {
        guard distanceMeters >= 10, duration > 0 else { return nil }
        return duration / (distanceMeters / 1000.0)
    }
}

struct KilometerSplit: Codable, Sendable, Identifiable, Hashable {
    var id: Int { kilometer }
    let kilometer: Int
    let splitDuration: TimeInterval
    let cumulativeDuration: TimeInterval
    let distanceMeters: Double

    var paceSecondsPerKm: Double {
        guard distanceMeters > 0 else { return splitDuration }
        return splitDuration / (distanceMeters / 1000.0)
    }
}

struct RunRecord: Codable, Sendable, Identifiable, Hashable {
    var id: UUID = UUID()
    let startDate: Date
    var endDate: Date
    var activeDuration: TimeInterval
    var totalDistanceMeters: Double
    var calories: Double
    var steps: Int
    var route: [RoutePoint]
    var segments: [ActivitySegment]
    var splits: [KilometerSplit]
    var syncedToHealthKit: Bool = false

    var distanceKm: Double { totalDistanceMeters / 1000.0 }

    var averagePaceSecondsPerKm: Double? {
        guard totalDistanceMeters >= 10, activeDuration > 0 else { return nil }
        return activeDuration / (totalDistanceMeters / 1000.0)
    }

    var averageCadenceSPM: Double? {
        guard steps > 0, activeDuration >= 10 else { return nil }
        return Double(steps) / (activeDuration / 60.0)
    }

    var averageStrideMeters: Double? {
        guard steps > 0, totalDistanceMeters >= 5 else { return nil }
        return totalDistanceMeters / Double(steps)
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

    var stationaryCount: Int {
        segments.filter { $0.kind == .stationary && $0.duration >= 5 }.count
    }

    var runningDistanceMeters: Double {
        segments.filter { $0.kind == .running }.reduce(0) { $0 + $1.distanceMeters }
    }

    var walkingDistanceMeters: Double {
        segments.filter { $0.kind == .walking }.reduce(0) { $0 + $1.distanceMeters }
    }

    var runningPaceSecondsPerKm: Double? {
        guard runningDistanceMeters >= 10, runningDuration > 0 else { return nil }
        return runningDuration / (runningDistanceMeters / 1000.0)
    }

    var walkingPaceSecondsPerKm: Double? {
        guard walkingDistanceMeters >= 10, walkingDuration > 0 else { return nil }
        return walkingDuration / (walkingDistanceMeters / 1000.0)
    }
}

struct ActiveRunDraft: Codable, Sendable {
    let startDate: Date
    var lastUpdated: Date
    var activeDuration: TimeInterval
    var totalDistanceMeters: Double
    var calories: Double
    var steps: Int
    var route: [RoutePoint]
    var segments: [ActivitySegment]
    var splits: [KilometerSplit]
    var lastAnnouncedKm: Int
    var lastSplitDistance: Double
    var lastSplitDuration: TimeInterval
}

struct UserSettings: Codable, Sendable {
    var voiceEnabled: Bool = true
    var voiceVolume: Double = 0.85
    var bodyWeightKg: Double = 65.0
    var autoSyncHealthKit: Bool = true
}

struct PeriodSummary: Sendable {
    let title: String
    let runCount: Int
    let distanceMeters: Double
    let duration: TimeInterval
    let calories: Double

    var distanceKm: Double { distanceMeters / 1000.0 }

    var averagePaceSecondsPerKm: Double? {
        guard distanceMeters >= 10, duration > 0 else { return nil }
        return duration / (distanceMeters / 1000.0)
    }
}
