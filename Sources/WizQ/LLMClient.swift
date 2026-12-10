import Foundation

final class KeyRing {
    private struct Slot {
        let key: String
        var cooldownUntil: Date = .distantPast
        var failCount: Int = 0
        var disabled: Bool = false
    }

    private var slots: [Slot]
    private var index = 0
    private let lock = NSLock()

    init(keys: [String]) {
        self.slots = keys.map { Slot(key: $0) }
    }

    var count: Int { slots.count }

    func nextKey() -> (index: Int, key: String)? {
        lock.lock()
        defer { lock.unlock() }
        guard !slots.isEmpty else { return nil }

        let now = Date()
        for offset in 0..<slots.count {
            let idx = (index + offset) % slots.count
            if !slots[idx].disabled && slots[idx].cooldownUntil <= now {
                index = (idx + 1) % slots.count
                return (idx, slots[idx].key)
            }
        }

        for offset in 0..<slots.count {
            let idx = (index + offset) % slots.count
            if !slots[idx].disabled {
                index = (idx + 1) % slots.count
                return (idx, slots[idx].key)
            }
        }
        return nil
    }

    func markCooldown(index idx: Int, baseSeconds: TimeInterval) {
        lock.lock()
        defer { lock.unlock() }
        guard idx >= 0 && idx < slots.count else { return }
        slots[idx].failCount += 1
        let mult = pow(3.0, Double(min(slots[idx].failCount - 1, 3)))
        slots[idx].cooldownUntil = Date().addingTimeInterval(baseSeconds * mult)
    }

    func markSuccess(index idx: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard idx >= 0 && idx < slots.count else { return }
        slots[idx].failCount = 0
        slots[idx].cooldownUntil = .distantPast
    }

    func markDisabled(index idx: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard idx >= 0 && idx < slots.count else { return }
        slots[idx].disabled = true
    }
}

enum LLMClient {
    private static var cachedRing: KeyRing?
    private static let ringLock = NSLock()

    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8.0
        cfg.timeoutIntervalForResource = 12
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg)
    }()

    private static func ring(for config: WizQConfig) -> KeyRing {
        ringLock.lock()
        defer { ringLock.unlock() }
        if let r = cachedRing { return r }
        let keys = config.provider == "ollama" && config.resolvedKeys.isEmpty ? ["ollama"] : config.resolvedKeys
        let r = KeyRing(keys: keys)
        cachedRing = r
        return r
    }

    static func ask(config: WizQConfig, system: String, user: String, jpegData: Data? = nil) async -> String? {
        let kr = ring(for: config)
        guard kr.count > 0 else {
            if config.verbose {
                fputs("[WizQ] Missing API keys. Set WIZQ_API_KEYS or edit \(WizQConfig.defaultConfigURL.path)\n", stderr)
            }
            return nil
        }

        for attempt in 0..<kr.count {
            guard let entry = kr.nextKey() else { break }

            let req: URLRequest
            if config.provider == "gemini" {
                let base = config.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let urlStr = "\(base)/\(config.model):generateContent?key=\(entry.key)"
                guard let url = URL(string: urlStr) else { return nil }
                var r = URLRequest(url: url)
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                var userParts: [[String: Any]] = [["text": user]]
                if let jpegData {
                    userParts.append([
                        "inlineData": [
                            "mimeType": "image/jpeg",
                            "data": jpegData.base64EncodedString()
                        ]
                    ])
                }
                let payload: [String: Any] = [
                    "systemInstruction": ["parts": [["text": system]]],
                    "contents": [["role": "user", "parts": userParts]],
                    "generationConfig": [
                        "temperature": 0.0,
                        "maxOutputTokens": 512,
                        "thinkingConfig": ["thinkingBudget": 64]
                    ]
                ]
                r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
                req = r
            } else if config.provider == "anthropic" {
                guard let url = URL(string: config.endpoint) else { return nil }
                var r = URLRequest(url: url)
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.setValue(entry.key, forHTTPHeaderField: "x-api-key")
                r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                let payload: [String: Any] = [
                    "model": config.model,
                    "max_tokens": 8,
                    "temperature": 0.0,
                    "system": system,
                    "messages": [["role": "user", "content": user]]
                ]
                r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
                req = r
            } else if config.provider == "cohere" {
                guard let url = URL(string: config.endpoint) else { return nil }
                var r = URLRequest(url: url)
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.setValue("Bearer \(entry.key)", forHTTPHeaderField: "Authorization")
                let payload: [String: Any] = [
                    "model": config.model,
                    "temperature": 0.0,
                    "max_tokens": 4,
                    "messages": [
                        ["role": "system", "content": system],
                        ["role": "user", "content": user]
                    ]
                ]
                r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
                req = r
            } else {
                guard let url = URL(string: config.endpoint) else { return nil }
                var r = URLRequest(url: url)
                r.httpMethod = "POST"
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
                r.setValue("Bearer \(entry.key)", forHTTPHeaderField: "Authorization")
                let payload: [String: Any] = [
                    "model": config.model,
                    "temperature": 0.0,
                    "max_tokens": 8,
                    "messages": [
                        ["role": "system", "content": system],
                        ["role": "user", "content": user]
                    ]
                ]
                r.httpBody = try? JSONSerialization.data(withJSONObject: payload)
                req = r
            }

            do {
                let (data, resp) = try await session.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if status == 401 || status == 403 {
                    kr.markDisabled(index: entry.index)
                    if config.verbose {
                        fputs("[WizQ] Key #\(entry.index + 1) HTTP \(status) (disabled), failing over (\(attempt + 1)/\(kr.count))\n", stderr)
                    }
                    continue
                }
                if status == 429 || status >= 500 {
                    kr.markCooldown(index: entry.index, baseSeconds: status == 429 ? 120 : 15)
                    if config.verbose {
                        fputs("[WizQ] Key #\(entry.index + 1) HTTP \(status) (cooldown), failing over (\(attempt + 1)/\(kr.count))\n", stderr)
                    }
                    continue
                }

                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }
                if status >= 400 {
                    if config.verbose {
                        let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
                        fputs("[WizQ] Key #\(entry.index + 1) HTTP \(status): \(snippet)\n", stderr)
                    }
                    continue
                }

                if config.provider == "cohere",
                   let message = json["message"] as? [String: Any],
                   let content = message["content"] as? [[String: Any]],
                   let text = content.first?["text"] as? String {
                    kr.markSuccess(index: entry.index)
                    return text.trimmingCharacters(in: .whitespacesAndNewlines)
                }

                if config.provider == "gemini",
                   let candidates = json["candidates"] as? [[String: Any]],
                   let content = candidates.first?["content"] as? [String: Any],
                   let parts = content["parts"] as? [[String: Any]] {
                    let answerParts = parts.filter { ($0["thought"] as? Bool) != true }
                    if let text = (answerParts.last ?? parts.last)?["text"] as? String {
                        kr.markSuccess(index: entry.index)
                        return text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }

                if config.provider == "anthropic",
                   let content = json["content"] as? [[String: Any]],
                   let text = content.first?["text"] as? String {
                    return text.trimmingCharacters(in: .whitespacesAndNewlines)
                }

                if let choices = json["choices"] as? [[String: Any]],
                   let msg = choices.first?["message"] as? [String: Any],
                   let text = msg["content"] as? String {
                    return text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } catch {
                kr.markCooldown(index: entry.index, baseSeconds: 10)
                if config.verbose {
                    fputs("[WizQ] Key #\(entry.index + 1) error: \(error.localizedDescription)\n", stderr)
                }
            }
        }
        return nil
    }
}
