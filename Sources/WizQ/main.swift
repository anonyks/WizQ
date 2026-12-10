import Foundation
import AppKit
import ApplicationServices
import CoreGraphics
import IOKit.hid

enum HistoryLog {
    static let path = WizQConfig.projectRootURL.appendingPathComponent("wizq.log").path
    private static let lock = NSLock()
    private static let fmt: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        return f
    }()

    static func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let entry = "[\(fmt.string(from: Date()))] \(line)\n"
        guard let data = entry.data(using: .utf8) else { return }
        let fm = FileManager.default
        if !fm.fileExists(atPath: path) {
            fm.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o666])
            return
        }
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(data)
            try? fh.close()
        }
    }
}

final class StatusBadge {
    private let item: NSStatusItem
    private var clearWork: DispatchWorkItem?
    private let fontSize: CGFloat
    private let color: NSColor
    private let defaultDuration: TimeInterval

    init(fontSize: CGFloat = 7, colorSpec: String = "secondary", defaultDuration: TimeInterval = 4.0) {
        self.fontSize = max(5, min(24, fontSize))
        self.color = Self.parseColor(colorSpec)
        self.defaultDuration = max(0.5, defaultDuration)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        setIdle()

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
    }

    private static func parseColor(_ spec: String) -> NSColor {
        let s = spec.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch s {
        case "label", "primary": return .labelColor
        case "white": return .white
        case "black": return .black
        case "gray", "grey": return .systemGray
        case "red": return .systemRed
        case "green": return .systemGreen
        case "blue": return .systemBlue
        case "yellow": return .systemYellow
        case "orange": return .systemOrange
        case "secondary", "": return .secondaryLabelColor
        default:
            let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
            if (hex.count == 6 || hex.count == 8), let val = UInt64(hex, radix: 16) {
                if hex.count == 6 {
                    let r = CGFloat((val >> 16) & 0xFF) / 255.0
                    let g = CGFloat((val >> 8) & 0xFF) / 255.0
                    let b = CGFloat(val & 0xFF) / 255.0
                    return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
                } else {
                    let r = CGFloat((val >> 24) & 0xFF) / 255.0
                    let g = CGFloat((val >> 16) & 0xFF) / 255.0
                    let b = CGFloat((val >> 8) & 0xFF) / 255.0
                    let a = CGFloat(val & 0xFF) / 255.0
                    return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
                }
            }
            return .secondaryLabelColor
        }
    }

    private func setLabel(_ text: String) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular),
            .foregroundColor: color,
            .baselineOffset: 1.0
        ]
        item.button?.attributedTitle = NSAttributedString(string: text, attributes: attrs)
    }

    func setIdle() {
        DispatchQueue.main.async { [weak self] in
            self?.item.isVisible = false
        }
    }

    func hideImmediately() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.item.isVisible else { return }
            self.clearWork?.cancel()
            self.clearWork = nil
            self.item.isVisible = false
        }
    }

    func showAnswer(_ index: Int, duration: TimeInterval? = nil) {
        let letters = ["", "a", "b", "c", "d", "e", "f", "g", "h", "i"]
        let label = (index >= 1 && index < letters.count) ? letters[index] : "\(index)"
        showTemporary(label, duration: duration ?? defaultDuration)
    }

    func showCheck(_ isCorrect: Bool, duration: TimeInterval = 2.0) {
        showTemporary(isCorrect ? "✓" : "✕", duration: duration)
    }

    func showStatus(_ symbol: String, duration: TimeInterval = 1.5) {
        showTemporary(symbol, duration: duration)
    }

    private func showTemporary(_ text: String, duration: TimeInterval) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.clearWork?.cancel()
            self.setLabel(text)
            self.item.isVisible = true
            let work = DispatchWorkItem { [weak self] in
                self?.item.isVisible = false
            }
            self.clearWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        }
    }
}

final class WizQAgent {
    private let config: WizQConfig
    private let blinker = CapsLockBlinker()
    private let haptic = HapticPulse()
    var badge: StatusBadge?
    private var currentTask: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var lastTriggerAt: Date = .distantPast
    private let minTriggerGap: TimeInterval = 0.25
    private let lock = NSLock()

    init(config: WizQConfig) {
        self.config = config
    }

    var hapticBackendDescription: String {
        haptic.hasHardwareActuator ? "MultitouchSupport" : "NSHapticFeedback+Nudge"
    }

    func testHardware() {
        if config.verbose { print("[WizQ] Hardware test: 1x CapsLock blink + 1x haptic tap (id=\(config.hapticIntensity))") }
        blinker?.blink(times: 1, onMs: config.blinkOnMs, offMs: config.blinkOffMs)
        usleep(120_000)
        haptic.pulseCount(1, intensity: config.hapticIntensity, gapMs: config.hapticGapMs)
    }

    func answerAtCursor(trigger: String, blinkCapsLock: Bool, showBadge: Bool, vibrateHaptic: Bool = false) {
        guard let pt = CursorReader.mousePoint() else { return }
        guard let gen = startNewRequest() else { return }

        let task = Task {
            let t0 = CFAbsoluteTimeGetCurrent()
            let selected = CursorReader.focusedSelectedText(at: pt)
            guard !Task.isCancelled, isCurrent(gen) else { return }

            if selected.count >= 20 {
                let tCap = CFAbsoluteTimeGetCurrent()
                let sysPrompt = """
                Solve the multiple-choice question. Reply ONLY with a single digit: 1, 2, 3, 4, or 5 (A=1, B=2, C=3, D=4, E=5; True=1, False=2), or 0 if no question/options exist. Output ONLY the digit.
                """
                let reply = await LLMClient.ask(config: config, system: sysPrompt, user: selected)
                guard !Task.isCancelled, isCurrent(gen) else { return }
                let tLlm = CFAbsoluteTimeGetCurrent()
                handleAnswerReply(reply, trigger: trigger, inputLabel: "selection", capMs: Int((tCap - t0) * 1000), llmMs: Int((tLlm - tCap) * 1000), preview: selected, blinkCapsLock: blinkCapsLock, showBadge: showBadge, vibrateHaptic: vibrateHaptic)
                return
            }

            if selected.isEmpty, let axText = CursorReader.axQuestionAroundCursor(at: pt) {
                guard !Task.isCancelled, isCurrent(gen) else { return }
                let tCap = CFAbsoluteTimeGetCurrent()
                let sysPrompt = """
                Solve the multiple-choice question. Reply ONLY with a single digit: 1, 2, 3, 4, or 5 (A=1, B=2, C=3, D=4, E=5; True=1, False=2), or 0 if no complete question/options exist. Output ONLY the digit.
                """
                let reply = await LLMClient.ask(config: config, system: sysPrompt, user: axText)
                guard !Task.isCancelled, isCurrent(gen) else { return }
                let tLlm = CFAbsoluteTimeGetCurrent()
                let trimmed = reply?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !trimmed.isEmpty && trimmed != "0" && Self.parseAnswerIndex(reply) != nil {
                    handleAnswerReply(reply, trigger: trigger, inputLabel: "ax-tree", capMs: Int((tCap - t0) * 1000), llmMs: Int((tLlm - tCap) * 1000), preview: axText, blinkCapsLock: blinkCapsLock, showBadge: showBadge, vibrateHaptic: vibrateHaptic)
                    return
                }
            }

            if config.provider == "gemini",
               let jpeg = await CursorReader.captureJPEGData(at: pt, width: config.cropWidth, height: config.cropHeight) {
                guard !Task.isCancelled, isCurrent(gen) else { return }
                let tCap = CFAbsoluteTimeGetCurrent()
                let focusLine = selected.isEmpty ? "" : "\nFocus ONLY on the question containing the highlighted text: \"\(selected)\"."
                let sysPrompt = """
                Look at the cropped screenshot of a quiz/question.\(focusLine)
                If there is NO complete multiple-choice question with options visible, output ONLY '0'.
                Otherwise solve the question accurately (including any code block) and output ONLY the single digit 1, 2, 3, 4, or 5 corresponding to the option order top-to-bottom (A=1, B=2, C=3, D=4, E=5; True=1, False=2). Output ONLY 1 character.
                """
                let reply = await LLMClient.ask(config: config, system: sysPrompt, user: "Answer:", jpegData: jpeg)
                guard !Task.isCancelled, isCurrent(gen) else { return }
                let tLlm = CFAbsoluteTimeGetCurrent()
                let inputDesc = "screenshot(\(Int(config.cropWidth))x\(Int(config.cropHeight)),\(jpeg.count / 1024)KB,ax=\(AXIsProcessTrusted()),sel=\(selected.count))"
                handleAnswerReply(reply, trigger: trigger, inputLabel: inputDesc, capMs: Int((tCap - t0) * 1000), llmMs: Int((tLlm - tCap) * 1000), preview: selected.isEmpty ? "crop" : "sel-hint: \(selected)", blinkCapsLock: blinkCapsLock, showBadge: showBadge, vibrateHaptic: vibrateHaptic)
                return
            }

            let ctx = await CursorReader.captureContext(at: pt, width: config.cropWidth, height: config.cropHeight)
            guard !Task.isCancelled, isCurrent(gen) else { return }
            let tCap = CFAbsoluteTimeGetCurrent()
            guard !ctx.regionOCRText.isEmpty else {
                if config.verbose { print("[WizQ] Empty OCR around cursor \(pt)") }
                return
            }

            let sysPrompt = """
            Solve the multiple-choice question below.
            If there is NO complete question with options in the text, reply ONLY '0'.
            If multiple questions appear, solve ONLY the complete question containing or closest to: "\(ctx.nearestOCRLine)".
            Map the answer to its 1-based position in top-to-bottom option order (1st=1, 2nd=2, 3rd=3, 4th=4; True=1, False=2).
            Reply ONLY with that single digit (0, 1, 2, 3, 4, or 5). No words or explanation.
            """
            let reply = await LLMClient.ask(config: config, system: sysPrompt, user: ctx.regionOCRText)
            guard !Task.isCancelled, isCurrent(gen) else { return }
            let tLlm = CFAbsoluteTimeGetCurrent()
            handleAnswerReply(reply, trigger: trigger, inputLabel: "ocr(\(Int(config.cropWidth))x\(Int(config.cropHeight)))", capMs: Int((tCap - t0) * 1000), llmMs: Int((tLlm - tCap) * 1000), preview: ctx.regionOCRText, blinkCapsLock: blinkCapsLock, showBadge: showBadge, vibrateHaptic: vibrateHaptic)
        }
        setCurrentTask(task, gen: gen)
    }

    private func handleAnswerReply(_ reply: String?, trigger: String, inputLabel: String, capMs: Int, llmMs: Int, preview: String, blinkCapsLock: Bool, showBadge: Bool, vibrateHaptic: Bool) {
        let snippet = preview.replacingOccurrences(of: "\n", with: " | ").prefix(240)
        let lastLine = reply?.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .last ?? ""
        if lastLine == "0" || reply?.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("0") == true {
            let outDesc = showBadge ? "menubar(?)" : "none"
            let msg = "trigger=\(trigger) input=\(inputLabel) out=\(outDesc) No complete question (cap=\(capMs)ms llm=\(llmMs)ms) text='\(snippet)'"
            HistoryLog.append(msg)
            if config.verbose { print("[WizQ] \(msg)") }
            if showBadge { badge?.showStatus("?") }
            return
        }
        if let count = Self.parseAnswerIndex(reply) {
            let letters = ["", "a", "b", "c", "d", "e", "f", "g", "h", "i"]
            let letter = (count >= 1 && count < letters.count) ? letters[count] : "\(count)"
            var outputs: [String] = []
            if showBadge { outputs.append("menubar(\(letter))") }
            if blinkCapsLock { outputs.append("capslock(\(count)x)") }
            if vibrateHaptic { outputs.append("haptic(\(count)x)") }
            let outDesc = outputs.isEmpty ? "none" : outputs.joined(separator: "+")

            let msg = "trigger=\(trigger) input=\(inputLabel) out=\(outDesc) ans=\(count) raw='\(reply ?? "")' (cap=\(capMs)ms llm=\(llmMs)ms) text='\(snippet)'"
            HistoryLog.append(msg)
            if config.verbose { print("[WizQ] \(msg)") }
            if showBadge { badge?.showAnswer(count) }
            if blinkCapsLock { blinker?.blink(times: count, onMs: config.blinkOnMs, offMs: config.blinkOffMs) }
            if vibrateHaptic { haptic.pulseCount(count, intensity: config.hapticIntensity, gapMs: config.hapticGapMs) }
        } else {
            let outDesc = showBadge ? "menubar(?)" : "none"
            let msg = "trigger=\(trigger) input=\(inputLabel) out=\(outDesc) Unparsed reply='\(reply ?? "<nil>")' (cap=\(capMs)ms llm=\(llmMs)ms)"
            HistoryLog.append(msg)
            if config.verbose { print("[WizQ] \(msg)") }
            if showBadge { badge?.showStatus("?") }
        }
    }

    private static func parseAnswerIndex(_ reply: String?) -> Int? {
        guard let raw = reply?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let lastLine = lines.last ?? raw

        if lastLine.count == 1, let ch = lastLine.first, "12345".contains(ch) {
            return Int(String(ch))
        }
        let letters: [Character: Int] = ["A": 1, "B": 2, "C": 3, "D": 4, "E": 5]
        if let range = lastLine.range(of: #"(?:Option\s+|\b)([A-E])(?:\)|\.|\b)"#, options: .regularExpression),
           let ch = lastLine[range].last(where: { letters[$0] != nil }) {
            return letters[ch]
        }
        if let range = lastLine.range(of: #"\b[1-5]\b"#, options: [.regularExpression, .backwards]),
           let ch = lastLine[range].first {
            return Int(String(ch))
        }
        if let range = raw.range(of: #"\b[1-5]\b"#, options: [.regularExpression, .backwards]),
           let ch = raw[range].first {
            return Int(String(ch))
        }
        let upper = lastLine.uppercased()
        if upper.hasPrefix("TRUE") { return 1 }
        if upper.hasPrefix("FALSE") { return 2 }
        return nil
    }

    private func startNewRequest() -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        if now.timeIntervalSince(lastTriggerAt) < minTriggerGap { return nil }
        lastTriggerAt = now
        currentTask?.cancel()
        generation &+= 1
        return generation
    }

    private func setCurrentTask(_ task: Task<Void, Never>, gen: UInt64) {
        lock.lock()
        if generation == gen {
            currentTask = task
        } else {
            task.cancel()
        }
        lock.unlock()
    }

    private func isCurrent(_ gen: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return generation == gen
    }
}

// CLI Entrypoint
@discardableResult
func killOtherInstances() -> Int {
    let selfPID = getpid()
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
    p.arguments = ["-x", "wizq"]
    let pipe = Pipe()
    p.standardOutput = pipe
    try? p.run()
    p.waitUntilExit()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    let pids = (String(data: data, encoding: .utf8) ?? "")
        .split(whereSeparator: \.isNewline)
        .compactMap { pid_t($0.trimmingCharacters(in: .whitespaces)) }
        .filter { $0 != selfPID }

    for pid in pids {
        kill(pid, SIGTERM)
    }
    if !pids.isEmpty {
        usleep(150_000)
        for pid in pids where kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
    }
    return pids.count
}

let args = CommandLine.arguments
if args.contains("--kill") || args.contains("-k") {
    let killed = killOtherInstances()
    print("[WizQ] Killed \(killed) instance(s)")
    exit(0)
}

if args.contains("--stealth") {
    _ = killOtherInstances()
    let exePath = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath().path
    let child = Process()
    child.executableURL = URL(fileURLWithPath: exePath)
    child.arguments = ["--quiet"]
    child.standardInput = FileHandle.nullDevice
    child.standardOutput = FileHandle.nullDevice
    child.standardError = FileHandle.nullDevice
    try? child.run()
    usleep(150_000)

    let term = ProcessInfo.processInfo.environment["TERM_PROGRAM"] ?? ""
    if term == "Apple_Terminal" {
        let close = Process()
        close.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        close.arguments = ["-e", "tell application \"Terminal\" to close front window"]
        try? close.run()
    } else if term == "iTerm.app" {
        let close = Process()
        close.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        close.arguments = ["-e", "tell application \"iTerm2\" to close current window"]
        try? close.run()
    } else {
        kill(getppid(), SIGHUP)
    }
    exit(0)
}

if args.contains("--config") {
    let cfgURL = WizQConfig.projectRootURL.appendingPathComponent("wizq.json")
    if !FileManager.default.fileExists(atPath: cfgURL.path) {
        try? WizQConfig.writeTemplate(to: cfgURL)
    }
    print("[WizQ] Config: \(cfgURL.path)")
    if args.contains("--print") {
        if let text = try? String(contentsOf: cfgURL, encoding: .utf8) { print(text) }
        exit(0)
    }
    if let editor = ProcessInfo.processInfo.environment["EDITOR"], !editor.isEmpty {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = [editor, cfgURL.path]
        try? p.run()
        p.waitUntilExit()
    } else {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-e", cfgURL.path]
        try? p.run()
        p.waitUntilExit()
    }
    exit(0)
}

if args.contains("--setup") {
    let ax = AXIsProcessTrusted()
    let hid = IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted
    let scr = CGPreflightScreenCaptureAccess()

    print("[WizQ] Permissions: Accessibility=\(ax ? "OK" : "MISSING") InputMonitoring=\(hid ? "OK" : "MISSING") ScreenRecording=\(scr ? "OK" : "MISSING")")

    if !ax {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
    if !hid {
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }
    if !scr {
        _ = CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
    exit((ax && hid && scr) ? 0 : 1)
}

if args.contains("--init-config") {
    let target = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("wizq.json")
    try WizQConfig.writeTemplate(to: target)
    print("Wrote template config to \(target.path)")
    exit(0)
}

var config = WizQConfig.load()
if args.contains("--quiet") || args.contains("-q") {
    config.verbose = false
}

if config.resolvedKeys.isEmpty && config.provider != "ollama" {
    fputs("[WizQ] Missing API keys in \(WizQConfig.defaultConfigURL.path)\n", stderr)
    exit(1)
}

let agent = WizQAgent(config: config)

if args.contains("--test-hw") {
    agent.testHardware()
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
    exit(0)
}

if args.contains("--test-llm") {
    let sem = DispatchSemaphore(value: 0)
    Task {
        let reply = await LLMClient.ask(
            config: config,
            system: "Reply ONLY with a single digit 1-4.",
            user: "What is 2+2? A) 3 B) 4 C) 5 D) 6"
        )
        print("[WizQ] LLM test reply: \(reply ?? "<nil>") (keys=\(config.resolvedKeys.count))")
        sem.signal()
    }
    sem.wait()
    exit(0)
}

// Kill any previous wizq instance, then acquire single-instance lock
_ = killOtherInstances()
let lockPath = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(".wizq.\(getuid()).lock").path
let lockFD = open(lockPath, O_CREAT | O_RDWR, 0o600)
if lockFD >= 0 && flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
    if config.verbose { fputs("[WizQ] Another instance is already running.\n", stderr) }
    exit(0)
}

setbuf(stdout, nil)
let app = NSApplication.shared
app.setActivationPolicy(.accessory) // No Dock icon, no Cmd+Tab, allows menu bar badge
let statusBadge = StatusBadge(
    fontSize: config.badgeFontSize,
    colorSpec: config.badgeColor,
    defaultDuration: config.badgeDurationSec
)
agent.badge = statusBadge

// Warm AX trees for whichever app is frontmost now and for every app the user switches to.
if let front = NSWorkspace.shared.frontmostApplication {
    CursorReader.warmAccessibility(pid: front.processIdentifier)
}
let activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification,
    object: nil,
    queue: .main
) { note in
    guard let running = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
    CursorReader.warmAccessibility(pid: running.processIdentifier)
}
_ = activationObserver // keep the observer registered for the process lifetime

signal(SIGHUP, SIG_IGN)
signal(SIGINT, SIG_IGN)
signal(SIGTERM, SIG_IGN)
let sigIntSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
let sigTermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
sigIntSrc.setEventHandler { NSApp.terminate(nil) }
sigTermSrc.setEventHandler { NSApp.terminate(nil) }
sigIntSrc.resume()
sigTermSrc.resume()

let fourFinger = FourFingerTouch(holdSeconds: config.fourFingerHoldSeconds) {
    if config.verbose { print("[WizQ] 4-finger hold triggered (letter)") }
    agent.answerAtCursor(trigger: "4finger", blinkCapsLock: false, showBadge: true)
}

let holdSec = max(0.1, config.holdSeconds)

if config.verbose {
    print("""
    [WizQ] Running (provider=\(config.provider), model=\(config.model), keys=\(config.resolvedKeys.count), haptic=\(agent.hapticBackendDescription), 4finger=\(fourFinger.isActive))
      Hold Fn (\(holdSec)s)      : Show answer letter (a-e) in menu bar
      4-Finger Hold (\(config.fourFingerHoldSeconds)s): Show answer letter (a-e) in menu bar
      Hold Shift (\(holdSec)s)   : Blink Caps Lock for answer (1-5x)
      Hold Option (\(holdSec)s)  : Soft trackpad taps for answer (1-5x)
    """)
}

var fnHoldWorkItem: DispatchWorkItem?
var fnIsDown = false
var shiftHoldWorkItem: DispatchWorkItem?
var shiftIsDown = false
var optHoldWorkItem: DispatchWorkItem?
var optIsDown = false

NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
    let fnNow = event.modifierFlags.contains(.function)
    if fnNow && !fnIsDown {
        fnIsDown = true
        fnHoldWorkItem?.cancel()
        let item = DispatchWorkItem {
            if fnIsDown {
                if config.verbose { print("[WizQ] Long-press Fn triggered (letter)") }
                agent.answerAtCursor(trigger: "fn", blinkCapsLock: false, showBadge: true)
            }
        }
        fnHoldWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSec, execute: item)
    } else if !fnNow && fnIsDown {
        fnIsDown = false
        fnHoldWorkItem?.cancel()
        fnHoldWorkItem = nil
    }

    let shiftNow = event.modifierFlags.contains(.shift)
    if shiftNow && !shiftIsDown {
        shiftIsDown = true
        shiftHoldWorkItem?.cancel()
        let item = DispatchWorkItem {
            if shiftIsDown {
                if config.verbose { print("[WizQ] Long-press Shift triggered (capslock)") }
                agent.answerAtCursor(trigger: "shift", blinkCapsLock: true, showBadge: false)
            }
        }
        shiftHoldWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSec, execute: item)
    } else if !shiftNow && shiftIsDown {
        shiftIsDown = false
        shiftHoldWorkItem?.cancel()
        shiftHoldWorkItem = nil
    }

    let optNow = event.modifierFlags.contains(.option)
    if optNow && !optIsDown {
        optIsDown = true
        optHoldWorkItem?.cancel()
        let item = DispatchWorkItem {
            if optIsDown {
                if config.verbose { print("[WizQ] Long-press Option triggered (soft haptic)") }
                agent.answerAtCursor(trigger: "option", blinkCapsLock: false, showBadge: false, vibrateHaptic: true)
            }
        }
        optHoldWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + holdSec, execute: item)
    } else if !optNow && optIsDown {
        optIsDown = false
        optHoldWorkItem?.cancel()
        optHoldWorkItem = nil
    }
}

NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { event in
    // Cancel pending Fn/Shift/Option long-press if user is typing a combo or capital letter
    if fnIsDown {
        fnHoldWorkItem?.cancel()
        fnHoldWorkItem = nil
    }
    if shiftIsDown {
        shiftHoldWorkItem?.cancel()
        shiftHoldWorkItem = nil
    }
    if optIsDown {
        optHoldWorkItem?.cancel()
        optHoldWorkItem = nil
    }
}

NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
    statusBadge.hideImmediately()
}

app.run()
