import CoreAudio
import Foundation

/// A Razer USB sound device as macOS sees it. macOS has its own USB audio
/// driver, so recording needs nothing from this app.
public struct AudioEndpoint: Hashable, Sendable, Identifiable {
    public var id: AudioDeviceID
    public var uid: String
    public var name: String
    public var pid: UInt16
    public var inputChannels: Int
    public var outputChannels: Int
}

public enum AudioSystem {
    public static func endpoints() -> [AudioEndpoint] {
        ids().compactMap { id in
            guard uint(id, kAudioDevicePropertyTransportType) == kAudioDeviceTransportTypeUSB,
                  let model = string(id, kAudioDevicePropertyModelUID), let pid = razerPID(model: model),
                  let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return AudioEndpoint(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? "Razer audio", pid: pid,
                                 inputChannels: channels(id, kAudioDevicePropertyScopeInput),
                                 outputChannels: channels(id, kAudioDevicePropertyScopeOutput))
        }
    }

    /// Model IDs of USB devices end in "vendor:product", in hexadecimal.
    static func razerPID(model: String) -> UInt16? {
        let parts = model.split(separator: ":")
        guard parts.count >= 2, UInt16(parts[parts.count - 2], radix: 16) == Catalog.vendor else { return nil }
        return UInt16(parts[parts.count - 1], radix: 16)
    }

    public static var defaultInput: AudioDeviceID? {
        uint(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
    }
    @discardableResult
    public static func setDefaultInput(_ id: AudioDeviceID) -> Bool {
        set(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, id)
    }

    // MARK: Level, mute and quality

    public static func volume(_ id: AudioDeviceID, input: Bool) -> Float? {
        value(id, kAudioDevicePropertyVolumeScalar, scope(input), channel(id, input), Float(0))
    }
    /// The same control in decibels. It doesn't follow the slider in a straight line.
    public static func decibels(_ id: AudioDeviceID, input: Bool) -> Float? {
        value(id, kAudioDevicePropertyVolumeDecibels, scope(input), channel(id, input), Float(0))
    }
    @discardableResult
    public static func setVolume(_ id: AudioDeviceID, input: Bool, _ v: Float) -> Bool {
        let v = min(max(v, 0), 1)
        if settable(id, kAudioDevicePropertyVolumeScalar, scope(input), 0) {
            return set(id, kAudioDevicePropertyVolumeScalar, v, scope(input))
        }
        return [1, 2].map { set(id, kAudioDevicePropertyVolumeScalar, v, scope(input), $0) }.contains(true)
    }
    public static func muted(_ id: AudioDeviceID, input: Bool) -> Bool? {
        value(id, kAudioDevicePropertyMute, scope(input), 0, UInt32(0)).map { $0 != 0 }
    }
    @discardableResult
    public static func setMuted(_ id: AudioDeviceID, input: Bool, _ on: Bool) -> Bool {
        set(id, kAudioDevicePropertyMute, UInt32(on ? 1 : 0), scope(input))
    }

    // MARK: Hearing yourself in the microphone's own headphone socket

    private static let monitor = kAudioObjectPropertyScopePlayThrough
    /// The mic may offer one slider for both ears or one per ear.
    private static func monitorSliders(_ id: AudioDeviceID) -> [(AudioObjectPropertySelector, UInt32)] {
        for selector in [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyPlayThruVolumeScalar] {
            if settable(id, selector, monitor, 0) { return [(selector, 0)] }
            let ears = [UInt32(1), 2].filter { settable(id, selector, monitor, $0) }
            if !ears.isEmpty { return ears.map { (selector, $0) } }
        }
        return []
    }
    public static func monitorVolume(_ id: AudioDeviceID) -> Float? {
        monitorSliders(id).first.flatMap { value(id, $0.0, monitor, $0.1, Float(0)) }
    }
    public static func monitorDecibels(_ id: AudioDeviceID) -> Float? {
        monitorSliders(id).first.flatMap { slider in
            let selector = slider.0 == kAudioDevicePropertyVolumeScalar ? kAudioDevicePropertyVolumeDecibels : kAudioDevicePropertyPlayThruVolumeDecibels
            return value(id, selector, monitor, slider.1, Float(0))
        }
    }
    @discardableResult
    public static func setMonitorVolume(_ id: AudioDeviceID, _ v: Float) -> Bool {
        monitorSliders(id).map { set(id, $0.0, min(max(v, 0), 1), monitor, $0.1) }.contains(true)
    }
    public static func monitoring(_ id: AudioDeviceID) -> Bool? {
        if let on = value(id, kAudioDevicePropertyPlayThru, monitor, 0, UInt32(0)) { return on != 0 }
        return value(id, kAudioDevicePropertyMute, monitor, 0, UInt32(0)).map { $0 == 0 }
    }
    @discardableResult
    public static func setMonitoring(_ id: AudioDeviceID, _ on: Bool) -> Bool {
        set(id, kAudioDevicePropertyPlayThru, UInt32(on ? 1 : 0), monitor)
            || set(id, kAudioDevicePropertyMute, UInt32(on ? 0 : 1), monitor)
    }

    public static func sampleRate(_ id: AudioDeviceID) -> Double? {
        value(id, kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, 0, Double(0))
    }
    @discardableResult
    public static func setSampleRate(_ id: AudioDeviceID, _ rate: Double) -> Bool {
        set(id, kAudioDevicePropertyNominalSampleRate, rate)
    }
    public static func sampleRates(_ id: AudioDeviceID) -> [Double] {
        var a = address(kAudioDevicePropertyAvailableNominalSampleRates), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == 0, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.stride)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &ranges) == 0 else { return [] }
        return Set(ranges.map(\.mMaximum)).sorted()
    }

    // MARK: Core Audio plumbing

    private static func scope(_ input: Bool) -> AudioObjectPropertyScope {
        input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
    }
    /// Some devices only have per-channel sliders.
    private static func channel(_ id: AudioDeviceID, _ input: Bool) -> UInt32 {
        var a = address(kAudioDevicePropertyVolumeScalar, scope(input), 0)
        return AudioObjectHasProperty(id, &a) ? 0 : 1
    }
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                _ element: UInt32 = 0) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: element)
    }
    private static func value<T: BitwiseCopyable>(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                                 _ element: UInt32, _ start: T) -> T? {
        var a = address(s, scope, element), out = start, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(id, &a), AudioObjectGetPropertyData(id, &a, 0, nil, &size, &out) == 0 else { return nil }
        return out
    }
    private static func settable(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope, _ element: UInt32) -> Bool {
        var a = address(s, scope, element), yes: DarwinBoolean = false
        return AudioObjectHasProperty(id, &a) && AudioObjectIsPropertySettable(id, &a, &yes) == 0 && yes.boolValue
    }
    private static func set<T: BitwiseCopyable>(_ id: AudioObjectID, _ s: AudioObjectPropertySelector, _ v: T,
                               _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ element: UInt32 = 0) -> Bool {
        var a = address(s, scope, element), v = v
        guard settable(id, s, scope, element) else { return false }
        return AudioObjectSetPropertyData(id, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == 0
    }
    private static func uint(_ id: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32? {
        value(id, s, kAudioObjectPropertyScopeGlobal, 0, UInt32(0))
    }
    private static func string(_ id: AudioObjectID, _ s: AudioObjectPropertySelector) -> String? {
        var a = address(s), size = UInt32(MemoryLayout<CFString?>.size), out: Unmanaged<CFString>?
        guard AudioObjectHasProperty(id, &a), AudioObjectGetPropertyData(id, &a, 0, nil, &size, &out) == 0 else { return nil }
        return out?.takeRetainedValue() as String?
    }
    private static func ids() -> [AudioDeviceID] {
        var a = address(kAudioHardwarePropertyDevices), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == 0, size > 0 else { return [] }
        var out = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        return AudioObjectGetPropertyData(system, &a, 0, nil, &size, &out) == 0 ? out : []
    }
    private static func channels(_ id: AudioDeviceID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == 0, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == 0 else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
            .reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

/// Calls back on the main queue when sound devices come or go, or when a
/// setting of `device` changes, including from the microphone's own buttons.
public final class AudioWatcher {
    private final class Handler {
        var onChange: (() -> Void)?
        init(_ onChange: @escaping () -> Void) { self.onChange = onChange }
    }
    private let object: AudioObjectID
    private var watched: [AudioObjectPropertyAddress]
    private let handler: Unmanaged<Handler>
    /// A plain function, because Core Audio can't match a Swift closure again
    /// when it's time to remove it. Called on one of Core Audio's own threads.
    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, context in
        guard let context else { return 0 }
        let handler = Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue()
        DispatchQueue.main.async { handler.onChange?() }
        return 0
    }

    public init(device: AudioDeviceID? = nil, onChange: @escaping () -> Void) {
        object = device ?? AudioObjectID(kAudioObjectSystemObject)
        let selectors = device == nil ? [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice]
            : [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute, kAudioDevicePropertyPlayThru,
               kAudioDevicePropertyNominalSampleRate]
        watched = selectors.map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioObjectPropertyScopeWildcard,
                                       mElement: kAudioObjectPropertyElementWildcard)
        }
        handler = .passRetained(Handler(onChange))
        for i in watched.indices { AudioObjectAddPropertyListener(object, &watched[i], Self.listener, handler.toOpaque()) }
    }
    deinit {
        for i in watched.indices { AudioObjectRemovePropertyListener(object, &watched[i], Self.listener, handler.toOpaque()) }
        // A call may still be on its way, so let go a little later.
        DispatchQueue.main.async { [handler] in handler.takeUnretainedValue().onChange = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [handler] in handler.release() }
    }
}
