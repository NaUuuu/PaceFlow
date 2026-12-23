import Foundation
import CoreLocation

enum CoordinateTransform {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323

    /// Display-only WGS-84 -> GCJ-02 conversion for mainland China Apple Maps (Amap tiles).
    /// Stored GPS points, distance calculation, and Apple Health export ALWAYS remain raw WGS-84.
    static func displayCoordinate(from wgs84: CLLocationCoordinate2D) -> CLLocationCoordinate2D {
        if isOutOfChina(lat: wgs84.latitude, lon: wgs84.longitude) {
            return wgs84
        }
        var dLat = transformLat(x: wgs84.longitude - 105.0, y: wgs84.latitude - 35.0)
        var dLon = transformLon(x: wgs84.longitude - 105.0, y: wgs84.latitude - 35.0)
        let radLat = wgs84.latitude / 180.0 * .pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * .pi)
        return CLLocationCoordinate2D(latitude: wgs84.latitude + dLat, longitude: wgs84.longitude + dLon)
    }

    private static func isOutOfChina(lat: Double, lon: Double) -> Bool {
        lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * .pi) + 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLon(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * .pi) + 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
        return ret
    }
}

enum Formatters {
    static func distanceKm(_ meters: Double) -> String {
        String(format: "%.2f", max(0, meters) / 1000.0)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func pace(_ secondsPerKm: Double?) -> String {
        guard let pace = secondsPerKm, pace.isFinite, pace > 0, pace < 3600 else {
            return "--'--\""
        }
        let total = Int(pace.rounded())
        return String(format: "%d'%02d\"", total / 60, total % 60)
    }

    static func spokenDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return "\(h)小时\(m)分\(s)秒"
        }
        if m > 0 {
            return s > 0 ? "\(m)分\(s)秒" : "\(m)分钟"
        }
        return "\(s)秒"
    }

    static func spokenPace(_ secondsPerKm: Double) -> String {
        let total = max(0, Int(secondsPerKm.rounded()))
        let m = total / 60
        let s = total % 60
        return s > 0 ? "\(m)分\(s)秒" : "\(m)分整"
    }

    static func dateShort(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 HH:mm"
        return df.string(from: date)
    }
}
