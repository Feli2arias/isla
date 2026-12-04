import AppKit
import CoreBluetooth
import os

private let log = Logger(subsystem: "com.feli24a.isla", category: "proximity")

/// Locks the Mac when the chosen iPhone or Apple Watch walks away (like BLEUnlock, lock-only).
///
/// Devices on the same Apple ID keep a stable Bluetooth identifier even though their address
/// rotates, so we remember `CBPeripheral.identifier`, keep a connection and read its signal
/// strength every couple of seconds. Unlocking is left to macOS (Apple Watch / Touch ID).
@MainActor
@Observable
final class ProximityLock: NSObject {
    struct Candidate: Identifiable, Hashable {
        let id: UUID
        var name: String
        var rssi: Int
    }

    enum Zone { case unknown, near, far }

    /// How far you can walk before it locks.
    enum Sensitivity: String, CaseIterable, Identifiable {
        case close, medium, far
        var id: String { rawValue }
        var title: String {
            switch self {
            case .close: String(localized: "Apenas me alejo")
            case .medium: String(localized: "A unos metros")
            case .far: String(localized: "Cuando salgo del cuarto")
            }
        }
        var lockRSSI: Int {
            switch self {
            // Measured: the phone next to the Mac reads about -40.
            case .close: -60
            case .medium: -72
            case .far: -84
            }
        }
    }

    private(set) var candidates: [Candidate] = []
    private(set) var rssi: Int?
    private(set) var zone: Zone = .unknown
    private(set) var bluetoothReady = false
    private(set) var isPicking = false
    private(set) var deviceID: UUID?
    private(set) var deviceName: String?

    var isEnabled = false { didSet { if isEnabled != oldValue { enabledChanged() } } }
    var sensitivity: Sensitivity = .medium { didSet { UserDefaults.standard.set(sensitivity.rawValue, forKey: Key.sensitivity) } }

    /// Seconds below the threshold before locking (avoids locking when you just turn around).
    private static let lockDelay: TimeInterval = 6
    /// No readings at all for this long counts as "gone".
    private static let noSignalTimeout: TimeInterval = 60
    /// Quiet period after waking or unlocking: the first readings are noisy.
    private static let gracePeriod: TimeInterval = 25

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var target: CBPeripheral?
    @ObservationIgnored private var probing: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var samples: [Int] = []
    @ObservationIgnored private var lastRSSI: [UUID: Int] = [:]
    @ObservationIgnored private var farSince: Date?
    @ObservationIgnored private var lastSample = Date()
    @ObservationIgnored private var armed = true
    @ObservationIgnored private var graceUntil = Date()
    @ObservationIgnored private var tick: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    nonisolated private static let deviceInfoService = CBUUID(string: "180A")
    nonisolated private static let modelCharacteristic = CBUUID(string: "2A24")
    nonisolated private static let exposureService = CBUUID(string: "FD6F")

    private enum Key {
        static let device = "proximityLock.device"
        static let name = "proximityLock.name"
        static let enabled = "proximityLock.enabled"
        static let sensitivity = "proximityLock.sensitivity"
    }

    override init() {
        super.init()
        let defaults = UserDefaults.standard
        deviceID = defaults.string(forKey: Key.device).flatMap(UUID.init)
        deviceName = defaults.string(forKey: Key.name)
        sensitivity = Sensitivity(rawValue: defaults.string(forKey: Key.sensitivity) ?? "") ?? .medium
        isEnabled = defaults.bool(forKey: Key.enabled)
        // Property observers don't run inside init, so start watching by hand.
        if isEnabled {
            DispatchQueue.main.async { [weak self] in self?.enabledChanged() }
        }
    }

    // MARK: Picker

    func startPicker() {
        candidates = []
        lastRSSI = [:]
        isPicking = true
        ensureCentral()
        scan()
    }

    func stopPicker() {
        isPicking = false
        for peripheral in probing.values where peripheral != target && peripheral.identifier != deviceID {
            central?.cancelPeripheralConnection(peripheral)
        }
        probing = [:]
        if !isEnabled || target?.state == .connected { central?.stopScan() }
    }

    func select(_ candidate: Candidate) {
        deviceID = candidate.id
        deviceName = candidate.name
        UserDefaults.standard.set(candidate.id.uuidString, forKey: Key.device)
        UserDefaults.standard.set(candidate.name, forKey: Key.name)
        stopPicker()
        restartMonitor()
    }

    // MARK: Monitoring

    private func enabledChanged() {
        UserDefaults.standard.set(isEnabled, forKey: Key.enabled)
        if isEnabled {
            ensureCentral()
            installObservers()
            restartMonitor()
            tick = tick ?? Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.onTick() }
            }
            tick?.tolerance = 0.2
        } else {
            tick?.invalidate()
            tick = nil
            if let target { central?.cancelPeripheralConnection(target) }
            target = nil
            if !isPicking { central?.stopScan() }
            zone = .unknown
            rssi = nil
        }
    }

    private func ensureCentral() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func installObservers() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.startGrace() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startGrace() }
        })
    }

    private func scan() {
        guard let central, central.state == .poweredOn, !central.isScanning else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    private func restartMonitor() {
        if let target { central?.cancelPeripheralConnection(target) }
        target = nil
        samples = []
        rssi = nil
        zone = .unknown
        farSince = nil
        lastSample = Date()
        startGrace()
        guard isEnabled, let central, central.state == .poweredOn, let deviceID else { return }
        target = central.retrievePeripherals(withIdentifiers: [deviceID]).first
        target?.delegate = self
        if let target { central.connect(target) }
        scan()
    }

    private func onTick() {
        // Bluetooth off or resetting: no readings is not the same as "you left".
        guard let target, central?.state == .poweredOn else { return }
        switch target.state {
        case .connected: target.readRSSI()
        case .disconnected:
            central?.connect(target)
            scan()  // fall back to advertisements until it reconnects
        default: break
        }
        if Date().timeIntervalSince(lastSample) > Self.noSignalTimeout {
            rssi = nil
            samples = []
            evaluate(far: true)
        }
    }

    private func ingest(_ value: Int) {
        guard value < 0, value != 127 else { return }
        lastSample = Date()
        samples = Array((samples + [value]).suffix(5))
        let average = samples.reduce(0, +) / samples.count
        rssi = average
        log.debug("rssi \(value, privacy: .public) avg \(average, privacy: .public) state \(self.target?.state.rawValue ?? -1, privacy: .public)")
        if average >= sensitivity.lockRSSI + 10 { armed = true }
        evaluate(far: average < sensitivity.lockRSSI)
    }

    private func evaluate(far: Bool) {
        guard far else {
            farSince = nil
            zone = .near
            return
        }
        zone = .far
        let now = Date()
        guard now >= graceUntil else { return }  // the delay only starts counting after the grace period
        let since = farSince ?? now
        farSince = since
        guard isEnabled, armed, now >= graceUntil,
              now.timeIntervalSince(since) >= Self.lockDelay,
              !ScreenLock.isLocked else { return }
        armed = false
        ScreenLock.lockNow()
    }

    private func startGrace() {
        graceUntil = Date().addingTimeInterval(Self.gracePeriod)
        farSince = nil
        samples = []
        lastSample = Date()
    }

    fileprivate func centralChanged(_ central: CBCentralManager) {
        bluetoothReady = central.state == .poweredOn
        if bluetoothReady {
            lastSample = Date()
            farSince = nil
            if isEnabled { restartMonitor() }
            if isPicking { scan() }
        } else {
            rssi = nil
            zone = .unknown  // never lock because Bluetooth is off
        }
    }

    fileprivate func discovered(_ peripheral: CBPeripheral, advertisement: [String: Any], rssi value: Int) {
        if peripheral.identifier == deviceID {
            if target == nil {
                target = peripheral
                peripheral.delegate = self
            }
            if peripheral.state != .connected { ingest(value) }
        }
        guard isPicking, value > -75, value < 0 else { return }
        if (advertisement[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.contains(Self.exposureService) == true { return }
        if let index = candidates.firstIndex(where: { $0.id == peripheral.identifier }) {
            candidates[index].rssi = value
            return
        }
        // Only devices that turn out to be an iPhone or Apple Watch are listed (see readModel).
        lastRSSI[peripheral.identifier] = value
        guard probing[peripheral.identifier] == nil, probing.count < 30 else { return }
        probing[peripheral.identifier] = peripheral
        peripheral.delegate = self
        central?.connect(peripheral)
        // Don't keep strangers' devices connected: give each one a few seconds to say what it is.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, peripheral != target, peripheral.identifier != deviceID else { return }
            central?.cancelPeripheralConnection(peripheral)
        }
    }

    fileprivate func connected(_ peripheral: CBPeripheral) {
        if probing[peripheral.identifier] != nil { peripheral.discoverServices([Self.deviceInfoService]) }
        if peripheral == target {
            peripheral.readRSSI()
            // Connected readings are enough; scanning every nearby device just costs radio and CPU.
            if !isPicking { central?.stopScan() }
        }
    }

    fileprivate func readRSSI(_ peripheral: CBPeripheral, value: Int) {
        if peripheral == target { ingest(value) }
    }

    fileprivate func readModel(_ peripheral: CBPeripheral, model: String) {
        defer { if peripheral != target { central?.cancelPeripheralConnection(peripheral) } }
        // Strictly phones and watches: headphones, TVs and other Macs never show up.
        guard model.hasPrefix("iPhone") || model.hasPrefix("Watch"),
              !candidates.contains(where: { $0.id == peripheral.identifier }) else { return }
        // Once connected, iOS shares the name you gave the phone ("iPhone de Ana").
        let name = DeviceNames.friendly(model: model, advertisedName: peripheral.name)
        let candidate = Candidate(id: peripheral.identifier, name: name, rssi: lastRSSI[peripheral.identifier] ?? -60)
        candidates.append(candidate)
        // Your own phone (its name has your first name) is picked automatically.
        if deviceID == nil, model.hasPrefix("iPhone"), Self.isOwners(name) { select(candidate) }
    }

    fileprivate func renamed(_ peripheral: CBPeripheral) {
        guard let index = candidates.firstIndex(where: { $0.id == peripheral.identifier }), let name = peripheral.name else { return }
        candidates[index].name = name
        if deviceID == nil, name.localizedCaseInsensitiveContains("iphone"), Self.isOwners(name) {
            select(candidates[index])
        }
        if peripheral.identifier == deviceID {
            deviceName = name
            UserDefaults.standard.set(name, forKey: Key.name)
        }
    }

    /// "iPhone de Ana" / "Ana’s iPhone" for a Mac user named Ana.
    private static func isOwners(_ name: String) -> Bool {
        guard let first = NSFullUserName().split(separator: " ").first, first.count > 1 else { return false }
        return name.localizedCaseInsensitiveContains(first)
    }
}

extension ProximityLock: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { centralChanged(central) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let value = RSSI.intValue
        MainActor.assumeIsolated { discovered(peripheral, advertisement: advertisementData, rssi: value) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { connected(peripheral) }
    }

    nonisolated func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        MainActor.assumeIsolated { renamed(peripheral) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: (any Error)?) {
        guard error == nil else { return }
        let value = RSSI.intValue
        MainActor.assumeIsolated { readRSSI(peripheral, value: value) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: (any Error)?) {
        for service in peripheral.services ?? [] where service.uuid == ProximityLock.deviceInfoService {
            peripheral.discoverCharacteristics([ProximityLock.modelCharacteristic], for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        for characteristic in service.characteristics ?? [] { peripheral.readValue(for: characteristic) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: (any Error)?) {
        guard characteristic.uuid == ProximityLock.modelCharacteristic,
              let data = characteristic.value, let model = String(data: data, encoding: .utf8) else { return }
        MainActor.assumeIsolated { readModel(peripheral, model: model) }
    }
}

/// Locking and lock state, via the same private call macOS's own lock menu uses.
enum ScreenLock {
    static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    static func lockNow() {
        typealias Lock = @convention(c) () -> Int32
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            NSLog("Isla: no se pudo bloquear la pantalla")
            return
        }
        _ = unsafeBitCast(symbol, to: Lock.self)()
    }
}

/// "iPhone17,1" → "iPhone", "Watch7,3" → "Apple Watch".
enum DeviceNames {
    static func friendly(model: String, advertisedName: String?) -> String {
        let kind: String? =
            model.hasPrefix("iPhone") ? "iPhone" :
            model.hasPrefix("Watch") ? "Apple Watch" :
            model.hasPrefix("iPad") ? "iPad" :
            model.hasPrefix("Mac") ? "Mac" : nil
        if let name = advertisedName, !name.isEmpty, name != kind {
            guard let kind, !name.localizedCaseInsensitiveContains(kind) else { return name }
            return "\(name) (\(kind))"
        }
        return kind ?? advertisedName ?? model
    }
}
