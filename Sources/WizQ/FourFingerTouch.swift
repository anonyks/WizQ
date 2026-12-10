import Foundation

// Stationary 4-finger hold detector via MultitouchSupport.
final class FourFingerTouch {
    private typealias MTContactCallback = @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer?,
        Int32,
        Double,
        Int32
    ) -> Int32

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTRegisterContactFrameCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias MTUnregisterContactFrameCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias MTDeviceStopFn = @convention(c) (UnsafeMutableRawPointer) -> Void

    private static weak var sharedInstance: FourFingerTouch?

    private var handle: UnsafeMutableRawPointer?
    private var devices: [UnsafeMutableRawPointer] = []
    private var fnUnregister: MTUnregisterContactFrameCallbackFn?
    private var fnStop: MTDeviceStopFn?

    private let stateLock = NSLock()
    private var fourDownAt: Double = 0
    private var firedThisHold = false
    private var lastFireTime: Double = 0
    private let holdSeconds: Double
    private let cooldownSeconds: Double = 1.2
    private let onTrigger: () -> Void

    var isActive: Bool { !devices.isEmpty }

    init(holdSeconds: Double = 0.25, onTrigger: @escaping () -> Void) {
        self.holdSeconds = holdSeconds
        self.onTrigger = onTrigger
        Self.sharedInstance = self
        start()
    }

    deinit {
        stop()
        if Self.sharedInstance === self {
            Self.sharedInstance = nil
        }
    }

    private static let contactCallback: MTContactCallback = { _, _, numTouches, timestamp, _ in
        FourFingerTouch.sharedInstance?.handleFrame(numTouches: Int(numTouches), timestamp: timestamp)
        return 0
    }

    private func handleFrame(numTouches: Int, timestamp: Double) {
        var shouldFire = false
        stateLock.lock()
        if numTouches == 4 {
            if fourDownAt == 0 {
                fourDownAt = timestamp
                firedThisHold = false
            } else if !firedThisHold && (timestamp - fourDownAt) >= holdSeconds && (timestamp - lastFireTime) >= cooldownSeconds {
                firedThisHold = true
                lastFireTime = timestamp
                shouldFire = true
            }
        } else {
            fourDownAt = 0
            firedThisHold = false
        }
        stateLock.unlock()

        if shouldFire {
            DispatchQueue.main.async { [weak self] in
                self?.onTrigger()
            }
        }
    }

    private func start() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_LAZY) else { return }
        handle = h

        guard let symList = dlsym(h, "MTDeviceCreateList"),
              let symReg = dlsym(h, "MTRegisterContactFrameCallback"),
              let symUnreg = dlsym(h, "MTUnregisterContactFrameCallback"),
              let symStart = dlsym(h, "MTDeviceStart"),
              let symStop = dlsym(h, "MTDeviceStop") else {
            return
        }

        let fnList = unsafeBitCast(symList, to: MTDeviceCreateListFn.self)
        let fnReg = unsafeBitCast(symReg, to: MTRegisterContactFrameCallbackFn.self)
        fnUnregister = unsafeBitCast(symUnreg, to: MTUnregisterContactFrameCallbackFn.self)
        let fnStart = unsafeBitCast(symStart, to: MTDeviceStartFn.self)
        fnStop = unsafeBitCast(symStop, to: MTDeviceStopFn.self)

        guard let cfList = fnList()?.takeRetainedValue() else { return }
        let count = CFArrayGetCount(cfList)
        for i in 0..<count {
            guard let ptr = CFArrayGetValueAtIndex(cfList, i) else { continue }
            let dev = UnsafeMutableRawPointer(mutating: ptr)
            fnReg(dev, Self.contactCallback)
            fnStart(dev, 0)
            devices.append(dev)
        }
    }

    func stop() {
        for dev in devices {
            fnUnregister?(dev, Self.contactCallback)
            fnStop?(dev)
        }
        devices.removeAll()
        if let handle {
            dlclose(handle)
            self.handle = nil
        }
    }
}
