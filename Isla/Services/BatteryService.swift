import Foundation
import IOKit.ps
import IslaCore

struct Accessory: Equatable, Identifiable {
    var id: String { name }
    let name: String
    let percent: Int
    let isCharging: Bool
}

extension Notification.Name {
    static let islaPowerChanged = Notification.Name("isla.powerChanged")
}

/// Mac battery (public IOKit) plus Bluetooth headphones (accessory power sources).
@MainActor
@Observable
final class BatteryService {
    private static let accessoryInterval: TimeInterval = 15

    var percent = 100
    var isCharging = false
    var isPluggedIn = false
    var hasBattery = false
    var accessories: [Accessory] = []

    @ObservationIgnored var onPowerConnected: ((Int) -> Void)?
    @ObservationIgnored var onAccessoryConnected: ((Accessory) -> Void)?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var knownAccessories: Set<String>?

    func start() {
        readBattery(notify: false)
        if let source = IOPSNotificationCreateRunLoopSource({ _ in
            NotificationCenter.default.post(name: .islaPowerChanged, object: nil)
        }, nil)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            self.source = source
        }
        observer = NotificationCenter.default.addObserver(forName: .islaPowerChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readBattery(notify: true) }
        }
        pollAccessories()
        timer = Timer.scheduledTimer(withTimeInterval: Self.accessoryInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollAccessories() }
        }
        timer?.tolerance = 3
    }

    private func readBattery(notify: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }
        let wasPluggedIn = isPluggedIn
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description["Type"] as? String == "InternalBattery" else { continue }
            let current = description["Current Capacity"] as? Int ?? 0
            let maximum = max(description["Max Capacity"] as? Int ?? 100, 1)
            hasBattery = true
            percent = Int((Double(current) / Double(maximum) * 100).rounded())
            isCharging = description["Is Charging"] as? Bool ?? false
            isPluggedIn = description["Power Source State"] as? String == "AC Power"
        }
        if notify, hasBattery, isPluggedIn, !wasPluggedIn { onPowerConnected?(percent) }
    }

    private func pollAccessories() {
        Task {
            // IOKit remembers earbuds that are only nearby in their case; Bluetooth knows what is really connected.
            let candidates = AccessoryReader.read()
            // No headphones at all: nothing to confirm, skip the slow system_profiler call.
            guard !candidates.isEmpty else { return applyAccessories([]) }
            let connected = await AccessoryReader.connectedBluetoothNames()
            let current = candidates.filter { connected?.contains($0.name) ?? true }
            applyAccessories(current)
        }
    }

    private func applyAccessories(_ current: [Accessory]) {
        if current != accessories { accessories = current }
        let names = Set(current.map(\.name))
        if let known = knownAccessories {
            for accessory in current where !known.contains(accessory.name) {
                onAccessoryConnected?(accessory)
            }
        }
        knownAccessories = names
    }
}

/// `IOPSCopyPowerSourcesByType(4)` lists accessory batteries (AirPods, Magic devices).
/// It exists in IOKit but is not in the public headers, so it is looked up at runtime.
enum AccessoryReader {
    private typealias CopyByType = @convention(c) (Int32) -> Unmanaged<CFTypeRef>?
    private static let accessoryType: Int32 = 4

    private static let copyByType: CopyByType? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let symbol = dlsym(handle, "IOPSCopyPowerSourcesByType") else { return nil }
        return unsafeBitCast(symbol, to: CopyByType.self)
    }()

    static func connectedBluetoothNames() async -> Set<String>? {
        guard let result = await CommandRunner.run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"], timeout: 10),
              result.status == 0 else { return nil }
        return Headphones.connectedNames(fromSystemProfiler: result.output)
    }

    static func read() -> [Accessory] {
        guard let copyByType, let blob = copyByType(accessoryType)?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return [] }
        return list.compactMap { source -> Accessory? in
            guard let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  let name = description["Name"] as? String,
                  let current = description["Current Capacity"] as? Int else { return nil }
            let category = (description["Accessory Category"] as? String)?.lowercased() ?? ""
            let part = description["Part Identifier"] as? String
            let isCharging = (description["Is Charging"] as? Int ?? 0) != 0
            guard category.contains("head") || category.contains("audio") || name.lowercased().contains("airpods"),
                  !Headphones.isCase(name, part: part),
                  Headphones.isInUse(part: part, isCharging: isCharging, onExternalPower: description["Power Source State"] as? String == "AC Power") else { return nil }
            let maximum = max(description["Max Capacity"] as? Int ?? 100, 1)
            return Accessory(
                name: name,
                percent: Int((Double(current) / Double(maximum) * 100).rounded()),
                isCharging: isCharging
            )
        }
        // Left and right buds share a name: show the emptier one.
        .reduce(into: [String: Accessory]()) { merged, accessory in
            if let existing = merged[accessory.name], existing.percent <= accessory.percent { return }
            merged[accessory.name] = accessory
        }
        .values
        .sorted { $0.name < $1.name }
    }
}
