import ArchiveCore
import Foundation
import IOKit

/// Tells when an iPhone is on USB. It reads the Mac's own device list and sends nothing to the phone.
@MainActor
final class PhoneWatcher {
    private let port = IONotificationPortCreate(kIOMainPortDefault)
    private var iterators: [io_iterator_t] = []
    private let changed: (ConnectedPhone?) -> Void

    init(changed: @escaping (ConnectedPhone?) -> Void) {
        self.changed = changed
    }

    /// Lives as long as the app, so nothing is taken down again.
    func start() {
        guard iterators.isEmpty, let port else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passRetained(self).toOpaque()
        for event in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(port, event, Self.appleDevices(), { me, iterator in
                guard let me else { return }
                let watcher = Unmanaged<PhoneWatcher>.fromOpaque(me).takeUnretainedValue()
                PhoneWatcher.drain(iterator)
                MainActor.assumeIsolated { watcher.changed(PhoneWatcher.connectedPhone()) }
            }, me, &iterator)
            guard result == KERN_SUCCESS else { continue }
            Self.drain(iterator) // Arms the notification.
            iterators.append(iterator)
        }
        changed(Self.connectedPhone())
    }

    private nonisolated static func appleDevices() -> CFDictionary? {
        guard let matching = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary? else { return nil }
        // As a plain property: USB's own matching finds nothing when it gets a vendor without a product.
        matching[kIOPropertyMatchKey] = ["idVendor": 0x05AC]
        return matching
    }

    private nonisolated static func connectedPhone() -> ConnectedPhone? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, appleDevices(), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }
        while case let device = IOIteratorNext(iterator), device != 0 {
            defer { IOObjectRelease(device) }
            if text("USB Product Name", of: device) == "iPhone", let serial = text("USB Serial Number", of: device) {
                return ConnectedPhone(usbSerial: serial)
            }
        }
        return nil
    }

    private nonisolated static func text(_ key: String, of device: io_object_t) -> String? {
        IORegistryEntryCreateCFProperty(device, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let device = IOIteratorNext(iterator), device != 0 { IOObjectRelease(device) }
    }
}
