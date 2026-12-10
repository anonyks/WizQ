import Foundation
import IOKit
import IOKit.hid

// Drives Caps Lock LED via IOHIDDeviceSetValue (0x08/0x02), falling back to IOHIDSetModifierLockState.
final class CapsLockBlinker {
    private var manager: IOHIDManager?
    // Each physical device is opened once, even if it exposes several matching LED elements.
    private var openedDevices: [IOHIDDevice] = []
    private var ledTargets: [(device: IOHIDDevice, element: IOHIDElement)] = []

    // Always opened (not only as a fallback) so the real Caps Lock state can be read and restored.
    private var hidConnect: io_connect_t = 0
    private let blinkLock = NSLock()

    init?() {
        setupModifierConnection()
        setupDirectHIDLEDs()
        guard !ledTargets.isEmpty || hidConnect != 0 else { return nil }
    }

    deinit {
        // Leave the LED reflecting the real lock state, not a forced "off".
        if !ledTargets.isEmpty {
            setDirectLEDs(on: currentCapsLockState())
        }
        for dev in openedDevices { IOHIDDeviceClose(dev, IOOptionBits(kIOHIDOptionsTypeNone)) }
        if let manager {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        if hidConnect != 0 {
            IOServiceClose(hidConnect)
        }
    }

    private func setupDirectHIDLEDs() {
        let mgr = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(mgr, nil)
        guard IOHIDManagerOpen(mgr, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { return }
        manager = mgr

        guard let cfDevs = IOHIDManagerCopyDevices(mgr) else { return }
        let devs = (cfDevs as NSSet).allObjects.compactMap { $0 as! IOHIDDevice? }
        for dev in devs {
            guard let cfEls = IOHIDDeviceCopyMatchingElements(dev, nil, IOOptionBits(kIOHIDOptionsTypeNone)) else { continue }
            let els = (cfEls as NSArray).compactMap { $0 as! IOHIDElement? }
            let ledEls = els.filter { IOHIDElementGetUsagePage($0) == 0x08 && IOHIDElementGetUsage($0) == 0x02 }
            guard !ledEls.isEmpty else { continue }
            // Open the device once, then register every matching LED element under it.
            guard IOHIDDeviceOpen(dev, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else { continue }
            openedDevices.append(dev)
            for el in ledEls {
                ledTargets.append((dev, el))
            }
        }
    }

    private func setupModifierConnection() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != MACH_PORT_NULL else { return }
        defer { IOObjectRelease(service) }
        _ = IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &hidConnect)
    }

    private func currentCapsLockState() -> Bool {
        guard hidConnect != 0 else { return false }
        var state = false
        IOHIDGetModifierLockState(hidConnect, Int32(kIOHIDCapsLockState), &state)
        return state
    }

    // Returns false if any HID LED report write was rejected.
    @discardableResult
    private func setDirectLEDs(on: Bool) -> Bool {
        let val: CFIndex = on ? 1 : 0
        var allOK = true
        for target in ledTargets {
            let hidVal = IOHIDValueCreateWithIntegerValue(kCFAllocatorDefault, target.element, mach_absolute_time(), val)
            if IOHIDDeviceSetValue(target.device, target.element, hidVal) != kIOReturnSuccess {
                allOK = false
            }
        }
        return allOK
    }

    func blink(times: Int, onMs: UInt32, offMs: UInt32) {
        guard times > 0 else { return }
        blinkLock.lock()
        defer { blinkLock.unlock() }

        if !ledTargets.isEmpty, setDirectLEDs(on: false) {
            for i in 0..<times {
                setDirectLEDs(on: true)
                usleep(onMs * 1000)
                setDirectLEDs(on: false)
                if i + 1 < times {
                    usleep(offMs * 1000)
                }
            }
            // Re-sync the LEDs to the real lock state (the user may have toggled Caps Lock meanwhile).
            setDirectLEDs(on: currentCapsLockState())
            return
        }

        // Fallback: the direct LED path is unavailable or rejected. This toggles the real Caps Lock state,
        // so restore whatever state was present before the blink.
        guard hidConnect != 0 else { return }
        let saved = currentCapsLockState()
        defer { IOHIDSetModifierLockState(hidConnect, Int32(kIOHIDCapsLockState), saved) }

        for i in 0..<times {
            IOHIDSetModifierLockState(hidConnect, Int32(kIOHIDCapsLockState), true)
            usleep(onMs * 1000)
            IOHIDSetModifierLockState(hidConnect, Int32(kIOHIDCapsLockState), false)
            if i + 1 < times {
                usleep(offMs * 1000)
            }
        }
    }
}
