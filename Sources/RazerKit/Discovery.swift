import Foundation
import IOKit
import IOKit.usb

/// A Razer device plugged into this Mac.
public struct USBDevice: Hashable, Sendable, Identifiable {
    public var registryID: UInt64
    public var pid: UInt16
    public var name: String
    public var location: UInt32
    /// Interfaces that speak HID, in order.
    public var hidInterfaces: [UInt16]
    public var id: UInt64 { registryID }
}

public enum Discovery {
    static let className = "IOUSBHostDevice"

    public static func devices(vendor: UInt16 = Catalog.vendor) -> [USBDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == 0
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: [USBDevice] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard number(service, "idVendor") == Int(vendor), let pid = number(service, "idProduct") else { continue }
            var id: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &id)
            out.append(USBDevice(registryID: id, pid: UInt16(truncatingIfNeeded: pid),
                                 name: string(service, "USB Product Name") ?? "Razer device",
                                 location: UInt32(truncatingIfNeeded: number(service, "locationID") ?? 0),
                                 hidInterfaces: interfaces(service, class: 3)))
        }
        return out.sorted { ($0.pid, $0.location) < ($1.pid, $1.location) }
    }

    /// Docks and display hubs whose USB 2 half never connected. Their
    /// keyboards, mice and microphones stay invisible to every app.
    public static func hubsMissingUSB2() -> [String] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == 0
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var fast: [(controller: UInt32, name: String)] = [], slow: Set<UInt32> = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard number(service, "bDeviceClass") == 9 else { continue }
            let controller = UInt32(truncatingIfNeeded: number(service, "locationID") ?? 0) >> 24
            // USB 3 hubs report protocol 3; USB 2 hubs report 0, 1 or 2.
            if number(service, "bDeviceProtocol") == 3 {
                fast.append((controller, string(service, "USB Product Name") ?? "USB hub"))
            } else {
                slow.insert(controller)
            }
        }
        return fast.filter { !slow.contains($0.controller) }.map(\.name)
    }

    private static func property(_ s: io_service_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
    private static func number(_ s: io_service_t, _ key: String) -> Int? { (property(s, key) as? NSNumber)?.intValue }
    private static func string(_ s: io_service_t, _ key: String) -> String? { property(s, key) as? String }

    private static func interfaces(_ device: io_service_t, class wanted: Int) -> [UInt16] {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(device, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == 0
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var out: Set<UInt16> = []
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            if IOObjectConformsTo(child, "IOUSBHostInterface") != 0, number(child, "bInterfaceClass") == wanted,
               let n = number(child, "bInterfaceNumber") { out.insert(UInt16(n)) }
        }
        return out.sorted()
    }
}

/// Calls back on the main queue whenever a USB device comes or goes.
public final class HotplugMonitor {
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private let onChange: () -> Void

    public init(onChange: @escaping () -> Void) {
        self.onChange = onChange
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { context, iterator in
            HotplugMonitor.drain(iterator)
            Unmanaged<HotplugMonitor>.fromOpaque(context!).takeUnretainedValue().onChange()
        }
        for event in [kIOMatchedNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            if IOServiceAddMatchingNotification(port, event, IOServiceMatching(Discovery.className),
                                                callback, context, &iterator) == 0 {
                Self.drain(iterator)   // arms the notification
                iterators.append(iterator)
            }
        }
    }
    deinit {
        iterators.forEach { IOObjectRelease($0) }
        if let port { IONotificationPortDestroy(port) }
    }
    private static func drain(_ iterator: io_iterator_t) {
        while case let s = IOIteratorNext(iterator), s != 0 { IOObjectRelease(s) }
    }
}
