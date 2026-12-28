import AppKit
import RazerKit
import SwiftUI

struct AppSettings: Codable {
    /// Lighting chosen here, so it can be put back when a device reconnects.
    /// Keyed by model.
    var lighting: [String: DeviceSettings] = [:]
    var reapplyOnConnect = true
    var profiles: [Profile] = []
    var activeProfile: UUID?
    /// How things were before an app switched profiles. Saved, so that quitting
    /// in the middle doesn't leave the other app's buttons behind.
    var beforeSwitch: BeforeSwitch?
    var restWithDisplay = false
    /// Minutes without typing or moving the mouse; nil means never.
    var restAfter: Int?
    var hidesDockIcon = false

    init() {}
    /// Files from older versions lack the newer settings.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lighting = try c.decodeIfPresent([String: DeviceSettings].self, forKey: .lighting) ?? [:]
        reapplyOnConnect = try c.decodeIfPresent(Bool.self, forKey: .reapplyOnConnect) ?? true
        profiles = try c.decodeIfPresent([Profile].self, forKey: .profiles) ?? []
        activeProfile = try c.decodeIfPresent(UUID.self, forKey: .activeProfile)
        beforeSwitch = try c.decodeIfPresent(BeforeSwitch.self, forKey: .beforeSwitch)
        restWithDisplay = try c.decodeIfPresent(Bool.self, forKey: .restWithDisplay) ?? false
        restAfter = try c.decodeIfPresent(Int.self, forKey: .restAfter)
        hidesDockIcon = try c.decodeIfPresent(Bool.self, forKey: .hidesDockIcon) ?? false
    }
}

struct BeforeSwitch: Codable {
    var devices: [String: DeviceSettings]
    var profile: UUID?
}

enum SidebarItem: Hashable { case device(UInt64), profile(UUID) }

@MainActor
final class DeviceModel: ObservableObject, Identifiable {
    @Published private(set) var device: RazerDevice
    let id: UInt64
    @Published var state = DeviceState()
    /// Sound settings can change outside the app, for example with the mute
    /// button on the microphone, so the device is read again when they do.
    @Published var audio: AudioEndpoint? {
        didSet {
            guard audio != oldValue else { return }
            watcher = audio.map { AudioWatcher(device: $0.id) { [weak self] in MainActor.assumeIsolated { self?.soundChanged() } } }
            refresh()
        }
    }
    @Published var soundRevision = 0
    private var watcher: AudioWatcher?
    private var soundUpdate: DispatchWorkItem?
    @Published var isLoading = true
    /// The device is connected but doesn't answer, for example because the
    /// mouse behind a wireless receiver is asleep.
    @Published private(set) var isAway = false
    private var isLearned = false
    private var ready: @MainActor () -> Void = {}
    /// Changes the device missed, in order, to send once it answers again.
    private var missed: [(key: String, work: @Sendable (RazerDevice) throws -> Void)] = []
    private var check: DispatchWorkItem?
    /// How often to see whether a silent device is back.
    static var checkInterval: TimeInterval = 2
    /// Colours of single keys while those are shown instead of an effect.
    @Published var keys: [[RGB]]?
    /// Buttons and keys that don't do their factory job; nil until they're read.
    @Published var assignments: [Control: Assignment]?
    let meter = LevelMeter()
    @Published var message: String?
    /// Runs once the settings have been read for the first time.
    var onLoad: () -> Void = {}
    private let queue: DispatchQueue
    /// The same device, for work on `queue` only.
    nonisolated(unsafe) private var current: RazerDevice
    /// Changes on their way to the device; those with `waits` start a little later.
    private var pending: [String: (number: Int, waits: Bool, item: DispatchWorkItem)] = [:]
    private var edits = 0
    private var retry: DispatchWorkItem?

    var product: Product { device.product }
    var blankKeys: [[RGB]] {
        let grid = product.grid ?? (0, 0)
        return Array(repeating: Array(repeating: .black, count: grid.1), count: grid.0)
    }

    init(_ device: RazerDevice) {
        self.device = device
        current = device
        id = device.usb.registryID
        queue = DispatchQueue(label: "serpentine.device.\(id)", qos: .userInitiated)
    }

    /// Asks the device what it can do, then reads its settings.
    func start(_ ready: @escaping @MainActor () -> Void) {
        self.ready = ready
        check?.cancel()
        queue.async {
            guard self.current.answers() else { return self.reportAway() }
            let learned = self.current.learned()
            // Falling asleep halfway would leave some of its abilities out.
            guard learned.answers() else { return self.reportAway() }
            self.current = learned
            Task { @MainActor in
                self.device = learned
                self.isLearned = true
                self.isAway = false
                self.ready()
                self.sendMissed()
                self.refresh()
            }
        }
    }

    nonisolated private func reportAway() {
        Task { @MainActor in
            self.isAway = true
            self.checkSoon()
            guard self.isLoading else { return }
            self.isLoading = false   // nothing else should wait for it
            self.onLoad()
        }
    }
    private func checkSoon() {
        check?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        check = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.checkInterval, execute: item)
    }
    private func sendMissed() {
        let changes = missed
        missed = []
        // A newer change to the same setting is already on its way.
        for c in changes where pending[c.key] == nil { change(c.key, c.work) }
    }

    private func soundChanged() {
        soundUpdate?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.soundRevision += 1
                self?.refresh()
            }
        }
        soundUpdate = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: item)
    }

    func refresh() {
        guard isLearned else {
            if isAway { start(ready) }   // otherwise it's under way, and reads the settings itself
            return
        }
        let before = edits
        queue.async {
            guard self.current.answers() else { return self.reportAway() }
            let state = self.current.readState()
            guard self.current.answers() else { return self.reportAway() }
            Task { @MainActor in
                self.isAway = false
                self.sendMissed()   // counts as an edit, so it's all read again
                if self.edits == before { self.state = state }
            }
            let assignments = self.current.remappable.isEmpty ? nil : try? self.current.readAssignments()
            Task { @MainActor in
                guard self.edits == before else { return self.refreshSoon() }
                self.assignments = assignments
                guard self.isLoading else { return }
                self.isLoading = false
                self.onLoad()
            }
        }
    }
    /// What was read is out of date if a control moved meanwhile.
    private func refreshSoon() {
        retry?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
        retry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    /// Runs a change off the main thread. `key` merges rapid changes, such as
    /// dragging a slider, so only the latest one reaches the device.
    func change(_ key: String, delay: TimeInterval = 0, _ work: @escaping @Sendable (RazerDevice) throws -> Void) {
        pending[key]?.item.cancel()
        edits += 1
        let number = edits
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var problem: Error?
            do { try work(self.current) } catch { problem = error }
            Task { @MainActor in
                if self.pending[key]?.number == number { self.pending[key] = nil }
                if problem as? RazerError == .noReply {
                    // Keep the choice on screen and send it once the device is back.
                    self.missed.removeAll { $0.key == key }
                    self.missed.append((key, work))
                    self.message = nil
                    self.isAway = true
                    return self.checkSoon()
                }
                self.message = problem?.localizedDescription
                if problem != nil { self.refresh() }   // show what the device really has
            }
        }
        pending[key] = (number, delay > 0, item)
        queue.asyncAfter(deadline: .now() + delay, execute: item)
    }

    /// Sends changes that are still waiting for a slider to stop.
    func flush() {
        for change in pending.values.filter(\.waits).sorted(by: { $0.number < $1.number }) {
            nonisolated(unsafe) let item = change.item
            queue.async {
                item.perform()
                item.cancel()   // so it doesn't run again at its own time
            }
        }
        pending = pending.filter { !$1.waits }
    }

    /// Runs after every change still on its way to the device.
    func finish(in group: DispatchGroup, _ last: @escaping @Sendable (RazerDevice) -> Void) {
        flush()
        group.enter()
        queue.async {
            last(self.current)
            group.leave()
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var devices: [DeviceModel] = []
    @Published var selection: SidebarItem?
    @Published var brokenHubs: [String] = []
    @Published var showDemo = CommandLine.arguments.contains("--demo") { didSet { rescan() } }
    @Published var settings = AppSettings() { didSet { saveSoon() } }

    private var monitor: HotplugMonitor?
    private var soundMonitor: AudioWatcher?
    private var appMonitor: NSObjectProtocol?
    private var scheduled: DispatchWorkItem?
    private var pendingSave: DispatchWorkItem?
    private let file = URL.applicationSupportDirectory.appending(path: "Serpentine/settings.json")
    /// Uses pretend devices only and leaves saved settings alone.
    private let demoOnly: Bool

    init(demoOnly: Bool = false) {
        self.demoOnly = demoOnly
        if demoOnly {
            showDemo = true
            rescan()
            return
        }
        if let data = try? Data(contentsOf: file) {
            if let saved = try? JSONDecoder().decode(AppSettings.self, from: data) { settings = saved } else {
                // Keep a file that can't be read instead of writing over it.
                try? FileManager.default.moveItem(at: file, to: file.deletingLastPathComponent().appending(path: "settings unreadable \(Int(Date().timeIntervalSince1970)).json"))
            }
        }
        rescan()
        frontApp(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
        // A device brings several interfaces up one by one; wait for the last.
        monitor = HotplugMonitor { [weak self] in MainActor.assumeIsolated { self?.rescanSoon() } }
        appMonitor = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.frontApp(app?.bundleIdentifier) }
        }
        watchForRest()
        soundMonitor = AudioWatcher { [weak self] in MainActor.assumeIsolated { self?.rescanSoon() } }
    }

    private func rescanSoon() {
        scheduled?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.rescan() } }
        scheduled = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
    }

    /// Dragging a slider changes settings many times a second; write once it stops.
    private func saveSoon() {
        guard !demoOnly else { return }
        pendingSave?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        pendingSave = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    private func save() {
        guard !demoOnly else { return }
        pendingSave?.cancel()
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(settings).write(to: file, options: .atomic)
    }

    func rescan() {
        let known = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        func model(_ id: UInt64, _ open: () -> RazerDevice?) -> DeviceModel? {
            if let old = known[id] { return old }
            guard let device = open() else { return nil }
            let model = DeviceModel(device)
            model.onLoad = { [weak self] in if let app = self?.waitingApp { self?.frontApp(app) } }
            model.start { [weak self, weak model] in
                if let model, self?.settings.reapplyOnConnect == true, !device.isSimulated { self?.reapply(model) }
            }
            return model
        }
        devices = (demoOnly ? [] : Discovery.devices()).compactMap { usb in model(usb.registryID) { try? RazerDevice(usb: usb) } }
        if showDemo {
            devices += [0x0542, 0x024E, 0x00AA].enumerated().compactMap { i, pid in
                model(UInt64(i + 1)) { SimulatedTransport.device(pid: pid, id: UInt64(i + 1)) }
            }
        }
        let endpoints = AudioSystem.endpoints()
        for d in devices where !d.device.isSimulated {
            d.audio = endpoints.first { $0.pid == d.product.pid }
            d.soundRevision += 1   // the Mac's chosen microphone may have changed
        }
        brokenHubs = Discovery.hubsMissingUSB2()
        switch selection {
        case .device(let id) where devices.contains { $0.id == id }: break
        case .profile(let id) where settings.profiles.contains { $0.id == id }: break
        default: selection = devices.first.map { .device($0.id) }
        }
    }

    // MARK: Lighting

    /// Demo devices get their own entry, so trying things out never changes
    /// what a real device of the same model is given when it connects.
    private func key(_ d: DeviceModel) -> String {
        (d.device.isSimulated ? "demo-" : "") + String(format: "%04X", d.product.model)
    }

    func lighting(_ d: DeviceModel) -> DeviceSettings { settings.lighting[key(d)] ?? DeviceSettings() }

    func setEffect(_ effect: Effect, zones: [Zone], on d: DeviceModel) {
        var saved = lighting(d)
        saved.keys = nil
        d.keys = nil
        for z in zones {
            saved.effects["\(z.led.rawValue)"] = effect
            d.state.effects[z.led] = effect
        }
        settings.lighting[key(d)] = saved
        d.change("effect \(zones.map(\.led.rawValue))", delay: 0.05) { try $0.set(effect, on: zones) }
    }

    func setBrightness(_ percent: Int, zones: [Zone], on d: DeviceModel) {
        var saved = lighting(d)
        for z in zones {
            saved.brightness["\(z.led.rawValue)"] = percent
            d.state.brightness[z.led] = percent
        }
        settings.lighting[key(d)] = saved
        d.change("brightness \(zones.map(\.led.rawValue))", delay: 0.05) { try $0.setBrightness(percent: percent, on: zones) }
    }

    func setKeys(_ rows: [[RGB]], on d: DeviceModel) {
        d.keys = rows
        settings.lighting[key(d), default: DeviceSettings()].keys = rows
        d.change("effect", delay: 0.03) { try $0.showKeys(rows) }
    }

    private func reapply(_ d: DeviceModel) {
        guard let saved = settings.lighting[key(d)] else { return }
        d.keys = saved.keys.flatMap { d.product.fits($0) ? $0 : nil }
        d.change("reapply") { try $0.apply(saved) }
        keepResting(d)
    }

    func apply(_ look: Look, on d: DeviceModel) {
        setEffect(look.effect, zones: d.product.zones, on: d)
        setBrightness(look.brightness, zones: d.product.zones, on: d)
    }

    // MARK: Profiles

    /// Leaves out devices that haven't answered, such as a sleeping mouse.
    private func currentSettings() -> [String: DeviceSettings] {
        Dictionary(devices.filter { $0.state != DeviceState() }.map { (key($0), DeviceSettings($0.state, keys: $0.keys, assignments: $0.assignments)) }, uniquingKeysWith: { a, _ in a })
    }

    /// Saves how every connected device is set up now.
    @discardableResult
    func saveProfile(named name: String) -> Profile {
        var profile = Profile(name: name)
        profile.devices = currentSettings()
        settings.profiles.append(profile)
        settings.activeProfile = profile.id
        return profile
    }

    /// Replaces a profile's settings for the connected devices only.
    func updateProfile(_ id: UUID) {
        guard let i = settings.profiles.firstIndex(where: { $0.id == id }) else { return }
        settings.profiles[i].devices.merge(currentSettings()) { old, new in
            var new = new
            new.assignments = new.assignments ?? old.assignments   // they couldn't be read
            return new
        }
        settings.activeProfile = id
    }

    func deleteProfile(_ id: UUID) {
        settings.profiles.removeAll { $0.id == id }
        if settings.activeProfile == id { settings.activeProfile = nil }
        if selection == .profile(id) { selection = devices.first.map { .device($0.id) } }
    }

    /// Adds a copy, for example of a profile opened from a file.
    @discardableResult
    func addProfile(_ source: Profile, named name: String) -> UUID {
        var copy = Profile(name: name)
        copy.devices = source.devices   // an app can only belong to one profile
        settings.profiles.append(copy)
        return copy.id
    }

    func apply(_ profile: Profile) {
        settings.beforeSwitch = nil   // chosen by hand, so there's nothing to go back to
        settings.activeProfile = profile.id
        use(profile.devices)
    }

    private func use(_ setup: [String: DeviceSettings]) {
        for d in devices {
            guard let saved = setup[key(d)] else { continue }
            var look = DeviceSettings()
            (look.effects, look.brightness, look.keys) = (saved.effects, saved.brightness, saved.keys)
            settings.lighting[key(d)] = look
            d.keys = saved.keys.flatMap { d.product.fits($0) ? $0 : nil }
            d.flush()   // so nothing older lands on top of the profile
            d.change("profile") { try $0.apply(saved) }
            keepResting(d)
            d.refresh()   // runs after the change, on the same queue
        }
    }

    /// Profiles can switch by themselves when a chosen app comes to the front.
    /// Leaving that app puts back how things were, saved in a profile or not.
    func frontApp(_ bundleID: String?) {
        guard let bundleID, bundleID != Bundle.main.bundleIdentifier else { return }
        waitingApp = nil
        // Without knowing how things are now, they couldn't be put back later.
        guard !devices.contains(where: \.isLoading) else { waitingApp = bundleID; return }
        if let match = settings.profiles.first(where: { $0.apps.contains(bundleID) }) {
            guard settings.activeProfile != match.id else { return }
            if settings.beforeSwitch == nil { settings.beforeSwitch = BeforeSwitch(devices: currentSettings(), profile: settings.activeProfile) }
            settings.activeProfile = match.id
            use(match.devices)
        } else if let before = settings.beforeSwitch {
            settings.beforeSwitch = nil
            settings.activeProfile = before.profile
            use(before.devices)
        }
    }
    private var waitingApp: String?

    // MARK: Buttons and keys

    func assign(_ a: Assignment?, to controls: [Control], on d: DeviceModel) {
        for c in controls { d.assignments?[c] = a == d.device.standard(c) ? nil : a }
        d.change("assign \(controls.map(\.key))") { device in for c in controls { try device.assign(a, to: c) } }
    }
    func resetAssignments(on d: DeviceModel) {
        d.assignments = [:]
        d.change("assign all") { try $0.apply(assignments: [:]) }
    }

    // MARK: Resting

    /// Lights go off while the display sleeps or nobody is at the Mac.
    @Published private(set) var isResting = false
    private var displayAsleep = false

    func checkRest() {
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let shouldRest = settings.restWithDisplay && displayAsleep || settings.restAfter.map { idle >= Double($0) * 60 } == true
        guard shouldRest != isResting else { return }
        isResting = shouldRest
        for d in devices where !d.product.zones.isEmpty {
            let keys = d.keys
            d.change("rest") { shouldRest ? $0.rest() : $0.wake(keys: keys) }
        }
    }
    /// Changing the lighting turns it on, so turn it off again.
    private func keepResting(_ d: DeviceModel) {
        if isResting { d.change("rest") { $0.rest() } }
    }

    /// Quitting must not leave the lights off or lose the last change.
    func finish() {
        save()
        let group = DispatchGroup(), resting = isResting
        for d in devices {
            let keys = d.keys
            d.finish(in: group) { if resting { $0.wake(keys: keys) } }
        }
        _ = group.wait(timeout: .now() + 5)
    }

    private func watchForRest() {
        let center = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displayAsleep = asleep; self?.checkRest() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isResting || self.settings.restAfter != nil else { return }
                self.checkRest()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: Microphone

    var microphone: DeviceModel? { devices.first { $0.product.isSeirenV2 } }

    func setMuted(_ on: Bool, on d: DeviceModel) {
        d.state.micMuted = on
        d.change("mute") { try $0.setMic(.mute, on ? 1 : 0) }
    }
}

extension RGB {
    var color: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }
    init(_ color: Color) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .green
        func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
        self.init(byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
    }
}
