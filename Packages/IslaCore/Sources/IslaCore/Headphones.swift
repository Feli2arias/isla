import Foundation

/// Display helpers for Bluetooth headphones reported by IOKit.
public enum Headphones {
    /// "Ana’s AirPods Max" → "AirPods Max".
    public static func shortName(_ name: String) -> String {
        for marker in ["’s ", "'s ", "´s "] {
            if let range = name.range(of: marker) {
                let rest = name[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
        }
        return name
    }

    /// SF Symbol that best matches the device name.
    public static func symbol(for name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpods.pro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("beats") { return "beats.headphones" }
        return "headphones"
    }

    /// Earbuds powered by their case (charging, or full but still on "AC Power") are in the case,
    /// not in your ears. Over-ear models ("Single") can be worn while charging.
    public static func isInUse(part: String?, isCharging: Bool, onExternalPower: Bool = false) -> Bool {
        switch part?.lowercased() {
        case "left", "right": !isCharging && !onExternalPower
        default: true
        }
    }

    /// Names under "device_connected" in `system_profiler SPBluetoothDataType -json`.
    public static func connectedNames(fromSystemProfiler data: Data) -> Set<String>? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let controller = (root["SPBluetoothDataType"] as? [[String: Any]])?.first else { return nil }
        let devices = controller["device_connected"] as? [[String: Any]] ?? []
        return Set(devices.flatMap(\.keys))
    }

    public static func isCase(_ name: String, part: String?) -> Bool {
        part?.lowercased() == "case" || name.lowercased().hasSuffix(" case")
    }
}
