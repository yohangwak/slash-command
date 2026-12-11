#if os(macOS)
import AppKit
import ApplicationServices

/// Ghostty exposes the terminal screen text as an accessibility (AX) text area. Reading it needs the Accessibility permission.
public enum GhosttyScreen {
    public static func trusted(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    /// The time (0.5 s) during which Ghostty returns the screen text without rebuilding it, plus some margin.
    public static let cacheMs = 520
    /// Within this window after a fresh AX build, identical text is treated as a cache hit for *polling sleep hints* only.
    /// Safety-critical `waitUntilFresh()` always uses the conservative `lastFetch` timestamp of the most recent read.
    static let cacheHitWindowMs = 450

    private static let clock = NSLock()
    /// Most recent read timestamp (always updated conservatively on every read; used by `waitUntilFresh()`).
    nonisolated(unsafe) private static var lastFetch: DispatchTime?
    /// Estimated AX cache build timestamp (used only to pace `remainingCacheMs()` polling sleeps).
    nonisolated(unsafe) private static var estimatedBuild: DispatchTime?
    nonisolated(unsafe) private static var lastLines: [String]?

    /// Pure cache-age tracker for `remainingCacheMs()` polling hints. Keeps the estimated build timestamp when an
    /// identical read arrives inside the cache hit window so repeated polls do not push the polling wake-up forward.
    /// Never used to shorten `waitUntilFresh()`.
    static func recordRead(nowNs: UInt64, lines: [String]?, lastFetchNs: UInt64?, lastLines: [String]?) -> (UInt64, [String]?) {
        guard let prevNs = lastFetchNs, nowNs >= prevNs else {
            return (nowNs, lines)
        }
        let elapsedMs = (nowNs - prevNs) / 1_000_000
        if let lines, let lastLines, lines == lastLines, elapsedMs < UInt64(cacheHitWindowMs) {
            return (prevNs, lastLines)
        }
        return (nowNs, lines)
    }

    static func remainingCacheMs(nowNs: UInt64, lastFetchNs: UInt64?) -> Int {
        guard let lastFetchNs, nowNs >= lastFetchNs else { return 0 }
        let elapsedMs = Int((nowNs - lastFetchNs) / 1_000_000)
        return max(0, cacheMs - elapsedMs)
    }

    /// Approximate milliseconds until Ghostty's AX cache expires and can reflect newly drawn text.
    /// Used only to pace polling loops (never to authorize a decision as fresh).
    public static func remainingCacheMs() -> Int {
        clock.lock()
        let build = estimatedBuild
        clock.unlock()
        guard let build else { return 0 }
        return remainingCacheMs(nowNs: DispatchTime.now().uptimeNanoseconds, lastFetchNs: build.uptimeNanoseconds)
    }

    /// Waits until `cacheMs` has passed since our last read, so that reading now gives a fresh screen.
    /// If this process has never read yet, it cannot know whether someone just read, so it waits the full time once.
    public static func waitUntilFresh() {
        clock.lock()
        let last = lastFetch
        clock.unlock()
        var wait = Double(cacheMs) / 1000
        if let last {
            let since = Double(DispatchTime.now().uptimeNanoseconds - last.uptimeNanoseconds) / 1_000_000_000
            wait -= since
        } else {
            // Read once to set Ghostty's cache time to now, then wait that long.
            _ = lines()
        }
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
    }

    /// The lines of the focused terminal's screen. nil if there is no permission or it was not found.
    public static func lines() -> [String]? {
        let fetched = fetch()
        let now = DispatchTime.now()
        clock.lock()
        // Conservative timestamp for `waitUntilFresh()` always moves to `now`.
        lastFetch = now
        let (updatedBuildNs, updatedLines) = recordRead(
            nowNs: now.uptimeNanoseconds,
            lines: fetched,
            lastFetchNs: estimatedBuild?.uptimeNanoseconds,
            lastLines: lastLines
        )
        estimatedBuild = DispatchTime(uptimeNanoseconds: updatedBuildNs)
        lastLines = updatedLines
        clock.unlock()
        return fetched
    }

    private static func fetch() -> [String]? {
        guard trusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: Detector.ghosttyBundleID).first else {
            return nil
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 2)

        var area = (attribute(element, kAXFocusedUIElementAttribute) as! AXUIElement?).flatMap { isTextArea($0) ? $0 : nil }
        if area == nil, let window = attribute(element, kAXFocusedWindowAttribute) {
            let win = window as! AXUIElement
            // Ghostty/macOS can momentarily return AXApplication itself as AXFocusedWindow (e.g. display sleep or focus
            // transition), whose children cycle back to AXApplication. Only walk genuine AXWindow elements, and fail
            // closed (nil) if the walk hits its node budget so an unfocused pane can never be mistaken for the only pane.
            if role(win) == (kAXWindowRole as String), let areas = textAreas(in: win) {
                area = focusedArea(in: areas) { (attribute($0, kAXFocusedAttribute) as? Bool) == true }
            }
        }
        guard let area, let text = attribute(area, kAXValueAttribute) as? String else { return nil }
        return text.components(separatedBy: "\n")
    }

    /// With a split window, exactly one pane must report focus before its text can authorize a write.
    static func focusedArea<T>(in areas: [T], isFocused: (T) -> Bool) -> T? {
        if areas.count == 1 { return areas[0] }
        let focused = areas.filter(isFocused)
        return focused.count == 1 ? focused[0] : nil
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func role(_ element: AXUIElement) -> String? {
        attribute(element, kAXRoleAttribute) as? String
    }

    private static func isTextArea(_ element: AXUIElement) -> Bool {
        role(element) == (kAXTextAreaRole as String)
    }

    static let maxWalkNodes = 256
    static let skipWalkRoles: Set<String> = [
        kAXApplicationRole as String,
        kAXMenuBarRole as String,
        kAXMenuRole as String,
        kAXScrollBarRole as String,
    ]

    /// Bounded, cycle-safe DFS for text areas inside an AXWindow.
    /// Returns `nil` if the node budget is exhausted before finishing the walk, so callers fail closed instead of
    /// picking an unfocused pane as if it were the only pane in the window.
    static func collectTextAreas<Node>(
        from root: Node,
        maxDepth: Int = 12,
        maxNodes: Int = maxWalkNodes,
        role: (Node) -> String?,
        children: (Node) -> [Node],
        equals: (Node, Node) -> Bool
    ) -> [Node]? {
        var found: [Node] = []
        var visited: [(node: Node, minDepth: Int)] = []
        var remaining = maxNodes
        var truncated = false
        func walk(_ node: Node, depth: Int) {
            if truncated { return }
            if let idx = visited.firstIndex(where: { equals($0.node, node) }) {
                // Re-visit only if reached at a strictly shallower depth (so a shared node first seen at maxDepth can still expand).
                guard depth < visited[idx].minDepth else { return }
                guard remaining > 0 else {
                    truncated = true
                    return
                }
                visited[idx].minDepth = depth
                remaining -= 1
            } else {
                guard remaining > 0 else {
                    truncated = true
                    return
                }
                visited.append((node, depth))
                remaining -= 1
            }
            let nodeRole = role(node)
            if nodeRole == (kAXTextAreaRole as String) {
                if !found.contains(where: { equals($0, node) }) { found.append(node) }
                return
            }
            if let nodeRole, skipWalkRoles.contains(nodeRole) { return }
            guard depth < maxDepth else { return }
            for child in children(node) {
                if truncated { return }
                walk(child, depth: depth + 1)
            }
        }
        walk(root, depth: 0)
        return truncated ? nil : found
    }

    private static func textAreas(in window: AXUIElement) -> [AXUIElement]? {
        collectTextAreas(
            from: window,
            role: { role($0) },
            children: { (attribute($0, kAXChildrenAttribute) as? [AXUIElement]) ?? [] },
            equals: { CFEqual($0, $1) }
        )
    }
}
#endif
