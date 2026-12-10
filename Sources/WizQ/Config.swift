import Foundation
import CoreGraphics

struct WizQConfig: Codable {
    var provider: String = "gemini"      // gemini | openai | anthropic | openrouter | ollama
    var apiKey: String = ""
    var apiKeys: [String] = []
    var model: String = ""
    var endpoint: String = ""
    var cropWidth: CGFloat = 760
    var cropHeight: CGFloat = 520
    var blinkOnMs: UInt32 = 400
    var blinkOffMs: UInt32 = 350
    var hapticIntensity: Int32 = 5
    var hapticGapMs: UInt32 = 550
    var badgeFontSize: CGFloat = 7
    var badgeColor: String = "secondary"
    var badgeDurationSec: Double = 4.0
    var holdSeconds: Double = 0.28
    var fourFingerHoldSeconds: Double = 0.25
    var answerOutput: String = "capslock"
    var enableCursorNudgeFallback: Bool = true
    var verbose: Bool = true

    init() {}

    init(provider: String, apiKey: String, apiKeys: [String] = [], model: String, endpoint: String,
         cropWidth: CGFloat, cropHeight: CGFloat, blinkOnMs: UInt32, blinkOffMs: UInt32,
         hapticIntensity: Int32 = 5, hapticGapMs: UInt32 = 550,
         badgeFontSize: CGFloat = 7, badgeColor: String = "secondary", badgeDurationSec: Double = 4.0,
         holdSeconds: Double = 0.28, fourFingerHoldSeconds: Double = 0.25,
         answerOutput: String = "capslock", enableCursorNudgeFallback: Bool, verbose: Bool) {
        self.provider = provider
        self.apiKey = apiKey
        self.apiKeys = apiKeys
        self.model = model
        self.endpoint = endpoint
        self.cropWidth = cropWidth
        self.cropHeight = cropHeight
        self.blinkOnMs = blinkOnMs
        self.blinkOffMs = blinkOffMs
        self.hapticIntensity = hapticIntensity
        self.hapticGapMs = hapticGapMs
        self.badgeFontSize = badgeFontSize
        self.badgeColor = badgeColor
        self.badgeDurationSec = badgeDurationSec
        self.holdSeconds = holdSeconds
        self.fourFingerHoldSeconds = fourFingerHoldSeconds
        self.answerOutput = answerOutput
        self.enableCursorNudgeFallback = enableCursorNudgeFallback
        self.verbose = verbose
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? "gemini"
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        apiKeys = try c.decodeIfPresent([String].self, forKey: .apiKeys) ?? []
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        endpoint = try c.decodeIfPresent(String.self, forKey: .endpoint) ?? ""
        cropWidth = try c.decodeIfPresent(CGFloat.self, forKey: .cropWidth) ?? 900
        cropHeight = try c.decodeIfPresent(CGFloat.self, forKey: .cropHeight) ?? 780
        blinkOnMs = try c.decodeIfPresent(UInt32.self, forKey: .blinkOnMs) ?? 400
        blinkOffMs = try c.decodeIfPresent(UInt32.self, forKey: .blinkOffMs) ?? 350
        hapticIntensity = try c.decodeIfPresent(Int32.self, forKey: .hapticIntensity) ?? 5
        hapticGapMs = try c.decodeIfPresent(UInt32.self, forKey: .hapticGapMs) ?? 550
        badgeFontSize = try c.decodeIfPresent(CGFloat.self, forKey: .badgeFontSize) ?? 7
        badgeColor = try c.decodeIfPresent(String.self, forKey: .badgeColor) ?? "secondary"
        badgeDurationSec = try c.decodeIfPresent(Double.self, forKey: .badgeDurationSec) ?? 4.0
        holdSeconds = try c.decodeIfPresent(Double.self, forKey: .holdSeconds) ?? 0.28
        fourFingerHoldSeconds = try c.decodeIfPresent(Double.self, forKey: .fourFingerHoldSeconds) ?? 0.25
        answerOutput = try c.decodeIfPresent(String.self, forKey: .answerOutput) ?? "capslock"
        enableCursorNudgeFallback = try c.decodeIfPresent(Bool.self, forKey: .enableCursorNudgeFallback) ?? true
        verbose = try c.decodeIfPresent(Bool.self, forKey: .verbose) ?? true
    }

    var resolvedKeys: [String] {
        var list = apiKeys.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !list.contains(apiKey) {
            list.insert(apiKey, at: 0)
        }
        return list
    }

    static let projectRootURL: URL = {
        let execURL = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
        let dir = execURL.deletingLastPathComponent()
        if dir.lastPathComponent == "bin" || dir.lastPathComponent == "release" || dir.lastPathComponent == "debug" {
            // Walk up from bin/ or .build/arm64-apple-macosx/release/
            var cur = dir
            for _ in 0..<4 {
                let candidate = cur.appendingPathComponent("wizq.json")
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return cur
                }
                cur = cur.deletingLastPathComponent()
            }
            if dir.lastPathComponent == "bin" {
                return dir.deletingLastPathComponent()
            }
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    }()

    static let defaultConfigURL: URL = {
        let fm = FileManager.default
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("wizq.json")
        if fm.fileExists(atPath: cwd.path) { return cwd }
        let rootCfg = projectRootURL.appendingPathComponent("wizq.json")
        if fm.fileExists(atPath: rootCfg.path) { return rootCfg }
        return cwd
    }()

    static func load() -> WizQConfig {
        var cfg = WizQConfig()
        let url = defaultConfigURL
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(WizQConfig.self, from: data) {
            cfg = decoded
        }

        let env = ProcessInfo.processInfo.environment
        if let p = env["WIZQ_PROVIDER"], !p.isEmpty { cfg.provider = p.lowercased() }
        if let ks = env["WIZQ_API_KEYS"], !ks.isEmpty {
            cfg.apiKeys = ks.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let k = env["WIZQ_API_KEY"], !k.isEmpty { cfg.apiKey = k }
        if let m = env["WIZQ_MODEL"], !m.isEmpty { cfg.model = m }
        if let e = env["WIZQ_ENDPOINT"], !e.isEmpty { cfg.endpoint = e }

        // Resolve provider defaults if model/endpoint are blank
        switch cfg.provider.lowercased() {
        case "openai":
            if cfg.endpoint.isEmpty { cfg.endpoint = "https://api.openai.com/v1/chat/completions" }
            if cfg.model.isEmpty { cfg.model = "gpt-4o-mini" }
        case "anthropic":
            if cfg.endpoint.isEmpty { cfg.endpoint = "https://api.anthropic.com/v1/messages" }
            if cfg.model.isEmpty { cfg.model = "claude-3-5-haiku-latest" }
        case "openrouter":
            if cfg.endpoint.isEmpty { cfg.endpoint = "https://openrouter.ai/api/v1/chat/completions" }
            if cfg.model.isEmpty { cfg.model = "google/gemini-2.5-flash" }
        case "ollama":
            if cfg.endpoint.isEmpty { cfg.endpoint = "http://127.0.0.1:11434/v1/chat/completions" }
            if cfg.model.isEmpty { cfg.model = "qwen2.5:7b" }
            if cfg.apiKey.isEmpty { cfg.apiKey = "ollama" }
        case "cohere":
            if cfg.endpoint.isEmpty { cfg.endpoint = "https://api.cohere.com/v2/chat" }
            if cfg.model.isEmpty { cfg.model = "command-a-03-2025" }
        default: // gemini (native generateContent for thinkingBudget: 0 speed)
            cfg.provider = "gemini"
            if cfg.endpoint.isEmpty {
                cfg.endpoint = "https://generativelanguage.googleapis.com/v1beta/models"
            }
            if cfg.model.isEmpty { cfg.model = "gemini-2.5-flash" }
        }
        return cfg
    }

    static func writeTemplate(to url: URL) throws {
        let template = WizQConfig(
            provider: "gemini",
            apiKey: "PUT_YOUR_API_KEY_HERE",
            model: "gemini-2.5-flash",
            endpoint: "",
            cropWidth: 760,
            cropHeight: 520,
            blinkOnMs: 150,
            blinkOffMs: 180,
            enableCursorNudgeFallback: true,
            verbose: true
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(template)
        try data.write(to: url)
    }
}
