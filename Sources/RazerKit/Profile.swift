import Foundation

/// Settings for one device that can be saved and put back. A nil field means
/// "leave that setting alone".
public struct DeviceSettings: Codable, Equatable, Sendable {
    /// Keyed by the light's number, because dictionaries with enum keys don't
    /// turn into readable JSON.
    public var effects: [String: Effect] = [:]
    public var brightness: [String: Int] = [:]
    public var keys: [[RGB]]?
    public var stages: DPIStages?
    public var pollingRate: Int?
    public var freeSpin: Bool?
    public var wheelAcceleration: Bool?
    public var smartReel: Bool?
    public var sleepSeconds: Int?
    public var lowPower: Int?
    public var liftOff: LiftOff?
    /// Buttons and keys that differ from the factory setup, by `Control.key`.
    /// Everything not listed goes back to its factory job.
    public var assignments: [String: Assignment]?
    public var micVolume: Int?
    public var highPass: Bool?
    public var limiter: Bool?
    public init() {}

    public init(_ s: DeviceState, keys: [[RGB]]? = nil, assignments: [Control: Assignment]? = nil) {
        self.assignments = assignments.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.key, $0.value) }) }
        (sleepSeconds, lowPower, liftOff) = (s.sleepSeconds, s.lowPower, s.liftOff)
        effects = Dictionary(uniqueKeysWithValues: s.effects.map { ("\($0.key.rawValue)", $0.value) })
        brightness = Dictionary(uniqueKeysWithValues: s.brightness.map { ("\($0.key.rawValue)", $0.value) })
        self.keys = keys
        (stages, pollingRate) = (s.stages, s.pollingRate)
        (freeSpin, wheelAcceleration, smartReel) = (s.freeSpin, s.wheelAcceleration, s.smartReel)
        (micVolume, highPass, limiter) = (s.micVolume, s.highPass, s.limiter)
    }

    public func effect(_ led: LED) -> Effect? { effects["\(led.rawValue)"] }
}

public enum LiftOff: String, Codable, CaseIterable, Sendable {
    case standard, low, medium, high
    public var title: String { self == .standard ? "Default" : rawValue.capitalized }
}

public struct Profile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Keyed by model, so a mouse's cable and its wireless receiver share settings.
    public var devices: [String: DeviceSettings] = [:]
    /// Apps that switch to this profile when they come to the front.
    public var apps: [String] = []
    public init(id: UUID = UUID(), name: String) { (self.id, self.name) = (id, name) }

    /// Reads a shared profile. Anything that could reach a device is checked
    /// again before it's sent, so a damaged file can't do more than fail.
    public init(file: Data) throws {
        self = try JSONDecoder().decode(Profile.self, from: file)
        name = String(name.prefix(60))
        apps = []
    }
    /// Without the list of apps, which says something about its owner's Mac.
    public func file() throws -> Data {
        var shared = self
        shared.apps = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(shared)
    }
}

/// Ready-made looks. They change lighting only, never how a device behaves.
public enum Look: String, CaseIterable, Sendable, Identifiable {
    case standard, focus, night, arcade, ocean, dark
    public var id: Self { self }

    public var title: String {
        switch self {
        case .standard: "Razer default"
        case .focus: "Focus"
        case .night: "Night"
        case .arcade: "Arcade"
        case .ocean: "Ocean"
        case .dark: "Lights off"
        }
    }
    public var effect: Effect {
        switch self {
        case .standard: .spectrum()
        case .focus: .solid(RGB(255, 236, 214))
        case .night: .solid(RGB(255, 96, 16))
        case .arcade: .wave(reversed: false)
        case .ocean: .breathing([RGB(0, 180, 255), RGB(0, 255, 170)])
        case .dark: .off
        }
    }
    public var brightness: Int {
        switch self {
        case .focus: 45
        case .night: 18
        default: 100
        }
    }
}
