import Foundation
import AppKit
import CoreGraphics
import ApplicationServices
import Vision
import ImageIO

struct CursorContext {
    let point: CGPoint
    let hoveredAXText: String
    let nearestOCRLine: String
    let regionOCRText: String
}

enum CursorReader {
    static func mousePoint() -> CGPoint? {
        CGEvent(source: nil)?.location
    }

    // Pre-warms Chromium/Electron accessibility off the main thread before queries run.
    static func warmAccessibility(pid: pid_t) {
        DispatchQueue.global(qos: .utility).async {
            let appAX = AXUIElementCreateApplication(pid)
            AXUIElementSetAttributeValue(appAX, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    static func focusedSelectedText(at pt: CGPoint? = nil) -> String {
        let sys = AXUIElementCreateSystemWide()
        var appRef: CFTypeRef?
        var appAX: AXUIElement?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
           let appEl = appRef {
            let ax = appEl as! AXUIElement
            appAX = ax
            AXUIElementSetAttributeValue(ax, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(ax, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }

        var candidates: [AXUIElement] = []
        var focusedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
           let el = focusedRef {
            candidates.append(el as! AXUIElement)
        }
        if let appAX {
            var appFocusedRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appAX, kAXFocusedUIElementAttribute as CFString, &appFocusedRef) == .success,
               let el = appFocusedRef {
                candidates.append(el as! AXUIElement)
            }
        }
        if let pt {
            var posRef: AXUIElement?
            if AXUIElementCopyElementAtPosition(sys, Float(pt.x), Float(pt.y), &posRef) == .success,
               let el = posRef {
                candidates.append(el)
            }
        }
        if let appAX {
            var winRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appAX, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
               let win = winRef,
               let wa = findWebArea(win as! AXUIElement, depth: 0) {
                candidates.append(wa)
            }
        }

        for startEl in candidates {
            var cur: AXUIElement? = startEl
            for _ in 0..<24 {
                guard let el = cur else { break }
                if let text = readSelectedText(from: el) {
                    return text
                }
                var roleRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef) == .success,
                   (roleRef as? String) == "AXWindow" {
                    break
                }
                var parentRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parentRef) == .success,
                   let p = parentRef {
                    cur = (p as! AXUIElement)
                } else {
                    break
                }
            }
        }
        return ""
    }

    private static func findWebArea(_ el: AXUIElement, depth: Int) -> AXUIElement? {
        if depth > 8 { return nil }
        var roleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleRef) == .success,
           (roleRef as? String) == "AXWebArea" {
            return el
        }
        var chRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &chRef) == .success,
           let children = chRef as? [AXUIElement] {
            for child in children {
                if let found = findWebArea(child, depth: depth + 1) { return found }
            }
        }
        return nil
    }

    private static func readSelectedText(from el: AXUIElement) -> String? {
        var selectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &selectedRef) == .success,
           let text = selectedRef as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }

        var markerRangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, "AXSelectedTextMarkerRange" as CFString, &markerRangeRef) == .success,
           let markerRange = markerRangeRef {
            var strRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                el,
                "AXStringForTextMarkerRange" as CFString,
                markerRange,
                &strRef
            ) == .success, let text = strRef as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }

        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
           let rangeVal = rangeRef {
            var strRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                el,
                kAXStringForRangeParameterizedAttribute as CFString,
                rangeVal,
                &strRef
            ) == .success, let text = strRef as? String {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    static func hoveredAXText(at pt: CGPoint) -> String {
        let sys = AXUIElementCreateSystemWide()
        var el: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(pt.x), Float(pt.y), &el) == .success,
              let element = el else { return "" }

        let attrs = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] as [CFString]
        var parts: [String] = []
        for attr in attrs {
            var val: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, attr, &val) == .success,
               let str = val as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty && !parts.contains(trimmed) {
                    parts.append(trimmed)
                }
            }
        }
        return parts.joined(separator: " | ")
    }

    static func axQuestionAroundCursor(at pt: CGPoint) -> String? {
        let sys = AXUIElementCreateSystemWide()
        var appRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(sys, kAXFocusedApplicationAttribute as CFString, &appRef) == .success,
           let appEl = appRef {
            AXUIElementSetAttributeValue(appEl as! AXUIElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }

        var elRef: AXUIElement?
        guard AXUIElementCopyElementAtPosition(sys, Float(pt.x), Float(pt.y), &elRef) == .success,
              let startEl = elRef else { return nil }

        // Walk up up to 8 levels until we find a container with both the question and option labels.
        var cur: AXUIElement? = startEl
        for _ in 0..<8 {
            guard let el = cur else { break }
            var collected: [String] = []
            var visited = 0
            collectAXText(el, into: &collected, visited: &visited, maxNodes: 260, depth: 0, maxDepth: 10)
            let joined = collected.joined(separator: "\n")
            if joined.count >= 40 && joined.count <= 6000 && looksLikeFullMCQ(lines: collected, joined: joined) {
                return joined
            }
            var parentRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXParentAttribute as CFString, &parentRef) == .success,
               let p = parentRef {
                cur = (p as! AXUIElement)
            } else {
                break
            }
        }
        return nil
    }

    private static func looksLikeFullMCQ(lines: [String], joined: String) -> Bool {
        let prefixes = ["A.", "A)", "A", "B.", "B)", "B", "C.", "C)", "C", "D.", "D)", "D"]
        var hits = 0
        for line in lines {
            let u = line.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if prefixes.contains(where: { u == $0 || u.hasPrefix($0 + " ") }) {
                hits += 1
            }
        }
        let hasTF = joined.localizedCaseInsensitiveContains("true") && joined.localizedCaseInsensitiveContains("false")
        return hits >= 2 || (joined.contains("?") && hasTF)
    }

    private static func collectAXText(
        _ el: AXUIElement,
        into out: inout [String],
        visited: inout Int,
        maxNodes: Int,
        depth: Int,
        maxDepth: Int
    ) {
        guard visited < maxNodes, depth <= maxDepth else { return }
        visited += 1

        for attr in [kAXValueAttribute, kAXTitleAttribute] as [CFString] {
            var val: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, attr, &val) == .success,
               let s = val as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && out.last != t {
                    out.append(t)
                }
            }
        }

        var childrenRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &childrenRef) == .success,
           let children = childrenRef as? [AXUIElement] {
            for child in children {
                if visited >= maxNodes { break }
                collectAXText(child, into: &out, visited: &visited, maxNodes: maxNodes, depth: depth + 1, maxDepth: maxDepth)
            }
        }
    }

    static func captureJPEGData(at pt: CGPoint, width: CGFloat, height: CGFloat) async -> Data? {
        guard let raw = await captureCropData(pt: pt, width: width, height: height, aboveRatio: 0.55),
              let src = CGImageSourceCreateWithData(raw as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }
        // Downscale 2x Retina capture to 1x (width x height) and compress at 0.45 (~55KB vs ~215KB)
        let targetW = Int(width)
        let targetH = Int(height)
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return raw
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let scaled = ctx.makeImage() else { return raw }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.45]) ?? raw
    }

    static func captureContext(at pt: CGPoint, width: CGFloat, height: CGFloat) async -> CursorContext {
        let axText = hoveredAXText(at: pt)
        guard let data = await captureCropData(pt: pt, width: width, height: height, aboveRatio: 0.35),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return CursorContext(point: pt, hoveredAXText: axText, nearestOCRLine: "", regionOCRText: "")
        }

        // Vision's y is bottom-left origin. The crop's top edge sits at (pt.y - h * 0.35) after the same clamping
        // captureCropData applies, so the cursor's row inside the image is computed from that actual crop origin.
        let bounds = activeDisplayBounds(containing: pt)
        let cropH = min(height, bounds.height)
        let cropTopY = max(bounds.minY, min(pt.y - height * 0.35, bounds.maxY - height))
        let cursorFromTop = (pt.y - cropTopY) / cropH
        let cursorNormalizedY = 1 - cursorFromTop

        let (allLines, nearest) = recognizeText(in: image, cursorNormalizedY: cursorNormalizedY, level: .accurate)
        return CursorContext(
            point: pt,
            hoveredAXText: axText,
            nearestOCRLine: nearest,
            regionOCRText: allLines.joined(separator: "\n")
        )
    }

    private static func captureCropData(pt: CGPoint, width: CGFloat, height: CGFloat, aboveRatio: CGFloat) async -> Data? {
        let bounds = activeDisplayBounds(containing: pt)
        let clampedX = Int(max(bounds.minX, min(pt.x - width / 2, bounds.maxX - width)))
        let clampedY = Int(max(bounds.minY, min(pt.y - height * aboveRatio, bounds.maxY - height)))
        let w = Int(min(width, bounds.width))
        let h = Int(min(height, bounds.height))

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("wz_\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        proc.arguments = ["-x", "-t", "jpg", "-R\(clampedX),\(clampedY),\(w),\(h)", tmp.path]
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else {
                fputs("[WizQ] screencapture exited \(proc.terminationStatus)\n", stderr)
                return nil
            }
            return try Data(contentsOf: tmp)
        } catch {
            fputs("[WizQ] Capture error: \(error.localizedDescription)\n", stderr)
            return nil
        }
    }

    private static func activeDisplayBounds(containing pt: CGPoint) -> CGRect {
        var displayIDs = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        if CGGetActiveDisplayList(8, &displayIDs, &count) == .success {
            for i in 0..<Int(count) {
                let b = CGDisplayBounds(displayIDs[i])
                if b.contains(pt) { return b }
            }
        }
        return CGDisplayBounds(CGMainDisplayID())
    }

    // Vision uses bottom-left normalized coords; cursor sits at (0.5, 0.5).
    private static func recognizeText(
        in cgImage: CGImage,
        cursorNormalizedY: CGFloat,
        level: VNRequestTextRecognitionLevel
    ) -> ([String], String) {
        var lines: [String] = []
        var bestLine = ""
        var bestDist = CGFloat.greatestFiniteMagnitude

        let req = VNRecognizeTextRequest { request, _ in
            guard let observations = request.results as? [VNRecognizedTextObservation] else { return }
            let sorted = observations.sorted { a, b in
                if abs(a.boundingBox.midY - b.boundingBox.midY) > 0.015 {
                    return a.boundingBox.midY > b.boundingBox.midY
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }
            for obs in sorted {
                guard let candidate = obs.topCandidates(1).first else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                lines.append(text)

                let box = obs.boundingBox
                let dx = max(0, max(box.minX - 0.5, 0.5 - box.maxX))
                let dy = max(0, max(box.minY - cursorNormalizedY, cursorNormalizedY - box.maxY))
                let dist = hypot(dx, dy)
                if dist < bestDist {
                    bestDist = dist
                    bestLine = text
                }
            }
        }
        req.recognitionLevel = level
        req.usesLanguageCorrection = false

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([req])
        return (lines, bestLine)
    }
}
