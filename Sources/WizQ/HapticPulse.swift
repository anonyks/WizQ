import Foundation
import AppKit
import CoreGraphics
import IOKit

// Trackpad haptic feedback via MultitouchSupport, falling back to NSHapticFeedbackManager.
final class HapticPulse {
    private typealias MTActuatorCreateFromDeviceIDFn = @convention(c) (UInt64) -> Unmanaged<AnyObject>?
    private typealias MTActuatorOpenFn = @convention(c) (AnyObject) -> Int32
    private typealias MTActuatorCloseFn = @convention(c) (AnyObject) -> Int32
    private typealias MTActuatorActuateFn = @convention(c) (AnyObject, Int32, UInt32, Float, Float) -> Int32

    private var handle: UnsafeMutableRawPointer?
    private var actuator: AnyObject?
    private var fnOpen: MTActuatorOpenFn?
    private var fnClose: MTActuatorCloseFn?
    private var fnActuate: MTActuatorActuateFn?
    private let pulseLock = NSLock()

    var hasHardwareActuator: Bool { actuator != nil }

    init() {
        setupPrivateActuator()
    }

    deinit {
        if let actuator, let fnClose {
            _ = fnClose(actuator)
        }
        if let handle {
            dlclose(handle)
        }
    }

    private func setupPrivateActuator() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_LAZY) else { return }
        handle = h

        guard let symCreate = dlsym(h, "MTActuatorCreateFromDeviceID"),
              let symOpen = dlsym(h, "MTActuatorOpen"),
              let symClose = dlsym(h, "MTActuatorClose"),
              let symActuate = dlsym(h, "MTActuatorActuate") else {
            return
        }

        let fnCreate = unsafeBitCast(symCreate, to: MTActuatorCreateFromDeviceIDFn.self)
        fnOpen = unsafeBitCast(symOpen, to: MTActuatorOpenFn.self)
        fnClose = unsafeBitCast(symClose, to: MTActuatorCloseFn.self)
        fnActuate = unsafeBitCast(symActuate, to: MTActuatorActuateFn.self)

        for id in Self.discoverMultitouchDeviceIDs() {
            if let unmanaged = fnCreate(id) {
                let obj = unmanaged.takeRetainedValue()
                if fnOpen?(obj) == 0 {
                    actuator = obj
                    return
                }
            }
        }
    }

    private static func discoverMultitouchDeviceIDs() -> [UInt64] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var ids: [UInt64] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let prop = IORegistryEntryCreateCFProperty(service, "Multitouch ID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
               let num = prop as? NSNumber {
                ids.append(num.uint64Value)
            }
        }
        return ids
    }

    // 1..5 haptic taps at configurable intensity (1..6) and gapMs.
    func pulseCount(_ count: Int, intensity: Int32 = 5, gapMs: UInt32 = 550) {
        guard count > 0 else { return }
        pulseLock.lock()
        defer { pulseLock.unlock() }

        let actID = max(1, min(6, intensity))
        if let actuator, let fnActuate {
            for i in 0..<count {
                _ = fnActuate(actuator, actID, 0, 0.0, 0.0)
                if i + 1 < count {
                    usleep(gapMs * 1000)
                }
            }
            return
        }

        for i in 0..<count {
            DispatchQueue.main.async {
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            }
            if i + 1 < count {
                usleep(gapMs * 1000)
            }
        }
    }
}
