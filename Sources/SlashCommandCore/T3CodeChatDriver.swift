#if os(macOS)
import AppKit
import ApplicationServices
import Foundation

/// Accessibility reader and driver bridge for T3 Code (`com.t3tools.t3code`) on macOS.
/// Never sends keystrokes or opens network connections; uses `AXManualAccessibility` and `AXPress` on verified UI controls.
public enum T3CodeView {
    /// Result of a passive inspection (never clicks or opens the model picker).
    public enum Inspection: Equatable, Sendable {
        case ready(pid: Int32, route: String, trigger: T3CodeChat.TriggerInfo, inferredAgent: Agent)
        case notTrusted
        case notRunning
        case pageNotReady
        case unreadable
        case notAChat
        case focusedInTerminal
        case ambiguousTriggers
        case unsupportedPicker
    }

    /// Asks T3 Code's Electron/Chromium process to expose its DOM accessibility tree. Lightweight and idempotent.
    @discardableResult
    public static func prepare(pid: pid_t) -> Bool {
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 2)
        return AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
    }

    /// Passively inspects the frontmost window of T3 Code without clicking or opening any popover.
    public static func inspect(pid: pid_t? = nil, waitIfNotReady: Bool = true) -> Inspection {
        guard GhosttyScreen.trusted() else { return .notTrusted }
        guard let resolvedPID = resolvePID(pid: pid) else { return .notRunning }
        let bridge = T3CodeAXBridge(pid: resolvedPID)
        let attempts = waitIfNotReady ? 5 : 1
        var sawWindowWithoutWebArea = false
        for attempt in 0..<attempts {
            switch bridge.inspectOnce() {
            case .ready(let trigger):
                if trigger.scanCut { return .unreadable }
                guard let url = trigger.url else { return .unreadable }
                guard let route = T3CodeChat.normalizedRoute(url: url) else { return .notAChat }
                switch trigger.focusState {
                case .terminal: return .focusedInTerminal
                case .unreadable: return .unreadable
                case .chat: break
                }
                if trigger.triggerCount == 0 { return .notAChat }
                if trigger.triggerCount > 1 { return .ambiguousTriggers }
                guard trigger.enabled != nil, trigger.expanded != nil else { return .unreadable }
                guard let info = T3CodeChat.parseTriggerDescription(trigger.description, visibleLabel: trigger.visibleLabel) else { return .unsupportedPicker }
                return .ready(pid: resolvedPID, route: route, trigger: info, inferredAgent: T3CodeChat.inferAgent(fromTriggerModel: info.modelDisplay))
            case .pageNotReady:
                sawWindowWithoutWebArea = true
                if attempt + 1 < attempts { Thread.sleep(forTimeInterval: 0.1) }
            case .noWindow:
                return .notAChat
            }
        }
        return sawWindowWithoutWebArea ? .pageNotReady : .notAChat
    }

    public static func resolvePID(pid: pid_t? = nil) -> pid_t? {
        if let pid {
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return nil }
            return pid
        }
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: Detector.t3CodeBundleID)
            .filter { !$0.isTerminated }
        return (running.first(where: \.isActive) ?? running.first)?.processIdentifier
    }

    static func makeDriver(pid: pid_t, expectedRoute: String) -> T3CodeChatDriver {
        T3CodeChatDriver(bridge: T3CodeAXBridge(pid: pid), expectedRoute: expectedRoute)
    }
}

/// Live macOS AX implementation of `T3CodeChatBridge`.
final class T3CodeAXBridge: T3CodeChatBridge {
    enum RawInspection {
        case ready(T3CodeChat.TriggerSnapshot)
        case pageNotReady
        case noWindow
    }

    private struct Node: Hashable {
        let element: AXUIElement
        init(_ element: AXUIElement) { self.element = element }
        static func == (a: Node, b: Node) -> Bool { CFEqual(a.element, b.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private let pid: pid_t
    private let appElement: AXUIElement

    /// Pinned on the first validated read so switching to another T3 Code window mid-flight fails closed.
    private var pinnedWindow: AXUIElement?
    private var cachedTrigger: AXUIElement?
    private var cachedProviders: [AXUIElement] = []
    private var cachedRows: [AXUIElement] = []
    private var cachedEfforts: [AXUIElement] = []

    init(pid: pid_t) {
        self.pid = pid
        self.appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(self.appElement, 2)
    }

    func inspectOnce() -> RawInspection {
        _ = AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let window = frontWindow() else { return .noWindow }
        let windowChanged: Bool
        if let pinned = pinnedWindow {
            windowChanged = !CFEqual(window, pinned)
        } else {
            pinnedWindow = window
            windowChanged = false
        }
        guard let webArea = findWebArea(under: window) else { return .pageNotReady }

        let url = urlString(of: webArea)
        let focusState = readFocusState()
        let scan = scanForTriggersAndDialogs(under: webArea)
        if windowChanged {
            cachedTrigger = nil
        } else if !scan.cut, scan.triggers.count == 1 {
            cachedTrigger = scan.triggers[0]
        } else {
            cachedTrigger = nil
        }

        let description: String
        let visibleLabel: String?
        let expanded: Bool?
        let enabled: Bool?
        if let trigger = scan.triggers.first, scan.triggers.count == 1 {
            description = (stringAttribute(trigger, "AXDescription") ?? stringAttribute(trigger, "AXTitle") ?? "")
            visibleLabel = firstStaticText(under: trigger)
            expanded = boolAttribute(trigger, "AXExpanded")
            enabled = boolAttribute(trigger, "AXEnabled")
        } else {
            description = ""
            visibleLabel = nil
            expanded = nil
            enabled = nil
        }

        return .ready(T3CodeChat.TriggerSnapshot(
            description: description,
            visibleLabel: visibleLabel,
            expanded: expanded,
            enabled: enabled,
            url: url,
            focusState: focusState,
            triggerCount: scan.triggers.count,
            hasOpenDialog: !scan.dialogs.isEmpty,
            scanCut: scan.cut,
            windowChanged: windowChanged
        ))
    }

    func readTrigger() -> T3CodeChat.TriggerSnapshot? {
        if case .ready(let snapshot) = inspectOnce() { return snapshot }
        return nil
    }

    func pressTrigger() -> Bool {
        if cachedTrigger == nil { _ = inspectOnce() }
        guard let trigger = cachedTrigger else { return false }
        return AXUIElementPerformAction(trigger, kAXPressAction as CFString) == .success
    }

    func readDialog() -> T3CodeChat.DialogSnapshot? {
        guard let window = frontWindow() else { return nil }
        if let pinned = pinnedWindow, !CFEqual(window, pinned) { return nil }
        guard let webArea = findWebArea(under: window) else { return nil }
        guard let dialog = findOpenDialog(under: webArea) else { return nil }

        var providerElements: [AXUIElement] = []
        var providers: [T3CodeChat.ProviderTab] = []
        var rawRowItems: [(element: AXUIElement, rawValue: String, selected: Bool, isExpandable: Bool, isCollapsible: Bool, favLabel: String?)] = []
        var effortGroups: [(label: String, elements: [AXUIElement], options: [T3CodeChat.EffortOption])] = []

        var seen: Set<Node> = [Node(appElement)]
        var visited = 0
        let maxNodes = 1000
        let maxDepth = 30
        var cut = false

        func collectProviders(under toolbar: AXUIElement, depth: Int) {
            guard depth <= maxDepth else { return }
            if visited >= maxNodes { cut = true; return }
            let node = Node(toolbar)
            guard seen.insert(node).inserted else { return }
            visited += 1
            for child in children(of: toolbar) {
                let role = stringAttribute(child, "AXRole") ?? ""
                if role == "AXCheckBox" {
                    let label = nonEmpty(stringAttribute(child, "AXTitle")) ?? nonEmpty(stringAttribute(child, "AXDescription")) ?? ""
                    let selected = intAttribute(child, "AXValue") == 1
                    let enabled = boolAttribute(child, "AXEnabled") == true
                    if !label.isEmpty {
                        providerElements.append(child)
                        providers.append(T3CodeChat.ProviderTab(label: label, selected: selected, enabled: enabled))
                    }
                } else {
                    collectProviders(under: child, depth: depth + 1)
                    if cut { return }
                }
            }
        }

        func collectRows(under list: AXUIElement, depth: Int) {
            guard depth <= maxDepth else { return }
            if visited >= maxNodes { cut = true; return }
            let node = Node(list)
            guard seen.insert(node).inserted else { return }
            visited += 1
            for child in children(of: list) {
                let role = stringAttribute(child, "AXRole") ?? ""
                if role == "AXStaticText" {
                    let hasPress = supportsAction(child, action: kAXPressAction as String)
                    let selectedAttr = boolAttribute(child, "AXSelected")
                    if hasPress || selectedAttr != nil {
                        let raw = nonEmpty(stringAttribute(child, "AXValue"))
                            ?? nonEmpty(stringAttribute(child, "AXTitle"))
                            ?? nonEmpty(stringAttribute(child, "AXDescription"))
                            ?? ""
                        if !raw.isEmpty {
                            let rowChildren = children(of: child)
                            let favButton = rowChildren.first { stringAttribute($0, "AXRole") == "AXButton" }
                            let favLabel = favButton.flatMap { nonEmpty(stringAttribute($0, "AXDescription")) ?? nonEmpty(stringAttribute($0, "AXTitle")) }
                            // Disclosure rows (`Show more` / `Show less` in any locale) have no favorite button and no provider separator.
                            let expandedAttr = boolAttribute(child, "AXExpanded")
                            let isDisclosure = favButton == nil && !raw.contains(" , ") && !raw.contains(", ")
                            let isExpandable = isDisclosure && expandedAttr == false
                            let isCollapsible = isDisclosure && expandedAttr == true
                            rawRowItems.append((child, raw, selectedAttr ?? false, isExpandable, isCollapsible, favLabel))
                        }
                        continue
                    }
                } else if role == "AXButton" {
                    let label = nonEmpty(stringAttribute(child, "AXTitle"))
                        ?? nonEmpty(stringAttribute(child, "AXDescription"))
                        ?? ""
                    if !label.isEmpty, boolAttribute(child, "AXExpanded") == false {
                        rawRowItems.append((child, label, false, true, false, nil))
                    }
                    continue
                }
                collectRows(under: child, depth: depth + 1)
                if cut { return }
            }
        }

        func collectEfforts(under group: AXUIElement, depth: Int,
                            elements: inout [AXUIElement], options: inout [T3CodeChat.EffortOption]) {
            guard depth <= maxDepth else { return }
            if visited >= maxNodes { cut = true; return }
            let node = Node(group)
            guard seen.insert(node).inserted else { return }
            visited += 1
            for child in children(of: group) {
                let role = stringAttribute(child, "AXRole") ?? ""
                if role == "AXRadioButton" {
                    let raw = nonEmpty(stringAttribute(child, "AXTitle"))
                        ?? nonEmpty(stringAttribute(child, "AXDescription"))
                        ?? ""
                    let clean = T3CodeChat.cleanEffortLabel(raw)
                    let selected = intAttribute(child, "AXValue") == 1
                    let enabled = boolAttribute(child, "AXEnabled")
                    if !clean.isEmpty {
                        elements.append(child)
                        options.append(T3CodeChat.EffortOption(rawTitle: raw, label: clean, selected: selected, enabled: enabled))
                    }
                } else {
                    collectEfforts(under: child, depth: depth + 1, elements: &elements, options: &options)
                    if cut { return }
                }
            }
        }

        func walkDialog(_ element: AXUIElement, depth: Int) {
            guard depth <= maxDepth else { return }
            if visited >= maxNodes { cut = true; return }
            let node = Node(element)
            guard seen.insert(node).inserted else { return }
            visited += 1

            let role = stringAttribute(element, "AXRole") ?? ""
            // Match the provider sidebar toolbar structurally (locale-independent: T3 Code translates "Providers").
            if role == "AXToolbar", providers.isEmpty {
                seen.remove(node)
                collectProviders(under: element, depth: depth)
                return
            } else if role == "AXList", rawRowItems.isEmpty {
                seen.remove(node)
                collectRows(under: element, depth: depth)
                return
            } else if role == "AXRadioGroup" {
                let label = nonEmpty(stringAttribute(element, "AXDescription"))
                    ?? nonEmpty(stringAttribute(element, "AXTitle"))
                    ?? ""
                seen.remove(node)
                var elems: [AXUIElement] = []
                var opts: [T3CodeChat.EffortOption] = []
                collectEfforts(under: element, depth: depth, elements: &elems, options: &opts)
                if !opts.isEmpty {
                    effortGroups.append((label, elems, opts))
                }
                return
            }
            for child in children(of: element) {
                walkDialog(child, depth: depth + 1)
                if cut { return }
            }
        }

        walkDialog(dialog, depth: 0)
        guard !cut else { return nil }

        let activeTabLabel = providers.first(where: \.selected)?.label
        let rowElements = rawRowItems.map(\.element)
        let rows = rawRowItems.map { item in
            T3CodeChat.parseModelRow(
                rawValue: item.rawValue,
                selected: item.selected,
                isExpandable: item.isExpandable,
                isCollapsible: item.isCollapsible,
                favoriteButtonLabel: item.favLabel,
                activeProviderLabel: activeTabLabel
            )
        }

        // Select the effort radio group (locale-independent: matches localized effort group names OR effort level labels,
        // never confusing a secondary radio group like Service Tier Standard/Fast).
        let chosenEffortGroup = effortGroups.first { T3CodeChat.isEffortRadioGroup(label: $0.label) }
            ?? effortGroups.first { T3CodeChat.looksLikeEffortOptions($0.options) }

        cachedProviders = providerElements
        cachedRows = rowElements
        cachedEfforts = chosenEffortGroup?.elements ?? []
        return T3CodeChat.DialogSnapshot(
            providers: providers,
            rows: rows,
            efforts: chosenEffortGroup?.options ?? [],
            hasEffortGroup: chosenEffortGroup != nil
        )
    }

    func pressProvider(index: Int) -> Bool {
        guard cachedProviders.indices.contains(index) else { return false }
        return AXUIElementPerformAction(cachedProviders[index], kAXPressAction as CFString) == .success
    }

    func pressRow(index: Int) -> Bool {
        guard cachedRows.indices.contains(index) else { return false }
        return AXUIElementPerformAction(cachedRows[index], kAXPressAction as CFString) == .success
    }

    func pressEffort(index: Int) -> Bool {
        guard cachedEfforts.indices.contains(index) else { return false }
        return AXUIElementPerformAction(cachedEfforts[index], kAXPressAction as CFString) == .success
    }

    // MARK: - AX Tree Navigation

    private func frontWindow() -> AXUIElement? {
        if let focused = elementAttribute(appElement, "AXFocusedWindow") { return focused }
        if let main = elementAttribute(appElement, "AXMainWindow") { return main }
        let windows = (rawAttribute(appElement, "AXWindows") as? [AXUIElement]) ?? []
        return windows.count == 1 ? windows[0] : nil
    }

    private func findWebArea(under window: AXUIElement) -> AXUIElement? {
        var level = [window]
        var seen: Set<Node> = [Node(appElement), Node(window)]
        var visited = 0
        for _ in 0..<14 where !level.isEmpty {
            var next: [AXUIElement] = []
            for element in level {
                visited += 1
                if visited > 400 { return nil }
                if stringAttribute(element, "AXRole") == "AXWebArea" { return element }
                for child in children(of: element) where seen.insert(Node(child)).inserted {
                    next.append(child)
                }
            }
            level = next
        }
        return nil
    }

    private func firstStaticText(under element: AXUIElement) -> String? {
        for child in children(of: element) {
            let role = stringAttribute(child, "AXRole") ?? ""
            if role == "AXStaticText", let text = nonEmpty(stringAttribute(child, "AXValue")) {
                return text
            }
            if let nested = firstStaticText(under: child) { return nested }
        }
        return nil
    }

    /// Walks `webArea` in reverse child order (composer and BaseUI portal dialogs live at the end of the DOM, after the message timeline)
    /// while skipping the sidebar navigation and terminal drawer landmarks so long threads never starve the node budget.
    private func scanForTriggersAndDialogs(under webArea: AXUIElement) -> (triggers: [AXUIElement], dialogs: [AXUIElement], cut: Bool) {
        var triggers: [AXUIElement] = []
        var dialogs: [AXUIElement] = []
        var seen: Set<Node> = [Node(appElement)]
        var visited = 0
        let maxNodes = 4000
        let maxDepth = 50
        var cut = false

        func walk(_ element: AXUIElement, depth: Int) {
            guard depth <= maxDepth else { return }
            if visited >= maxNodes { cut = true; return }
            let node = Node(element)
            guard seen.insert(node).inserted else { return }
            visited += 1

            let role = stringAttribute(element, "AXRole") ?? ""
            if role == "AXStaticText" || role == "AXImage" || role == "AXScrollBar" { return }
            let subrole = stringAttribute(element, "AXSubrole") ?? ""
            if subrole == "AXLandmarkNavigation" || subrole == "AXLandmarkComplementary" { return }

            if role == "AXPopUpButton", stringAttribute(element, "AXPopupValue") == "dialog" {
                triggers.append(element)
                return
            }
            if role == "AXGroup", subrole == "AXApplicationDialog" {
                dialogs.append(element)
                return
            }

            let kids = children(of: element)
            for child in kids.reversed() {
                walk(child, depth: depth + 1)
                if cut { return }
            }
        }

        walk(webArea, depth: 0)
        return (triggers, dialogs, cut)
    }

    /// Locates the open BaseUI model picker popover (`AXGroup` with `AXSubrole == "AXApplicationDialog"`),
    /// searching from the end of `webArea` where portals are mounted.
    private func findOpenDialog(under webArea: AXUIElement) -> AXUIElement? {
        var seen: Set<Node> = [Node(appElement)]
        var visited = 0
        let maxNodes = 2500
        let maxDepth = 45

        func walk(_ element: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth <= maxDepth, visited < maxNodes else { return nil }
            let node = Node(element)
            guard seen.insert(node).inserted else { return nil }
            visited += 1

            let role = stringAttribute(element, "AXRole") ?? ""
            if role == "AXStaticText" || role == "AXImage" || role == "AXScrollBar" { return nil }
            let subrole = stringAttribute(element, "AXSubrole") ?? ""
            if subrole == "AXLandmarkNavigation" || subrole == "AXLandmarkComplementary" { return nil }
            if role == "AXGroup", subrole == "AXApplicationDialog" { return element }

            for child in children(of: element).reversed() {
                if let found = walk(child, depth: depth + 1) { return found }
                if visited >= maxNodes { break }
            }
            return nil
        }

        return walk(webArea, depth: 0)
    }

    /// Reads keyboard focus via `AXFocusedUIElement`. Returns `.unreadable` when the focus attribute cannot be read
    /// so unreadable focus never masquerades as "outside the embedded terminal".
    private func readFocusState() -> T3CodeChat.FocusState {
        guard let focused = elementAttribute(appElement, "AXFocusedUIElement") else { return .unreadable }
        var ancestors: [(role: String, subrole: String, description: String, classes: [String])] = []
        var current: AXUIElement? = focused
        var seen: Set<Node> = []
        var reachedRoot = false
        for _ in 0..<40 {
            guard let element = current, seen.insert(Node(element)).inserted else { break }
            let role = stringAttribute(element, "AXRole") ?? ""
            let subrole = stringAttribute(element, "AXSubrole") ?? ""
            let description = stringAttribute(element, "AXDescription") ?? ""
            let classes = (rawAttribute(element, "AXDOMClassList") as? [String]) ?? []
            ancestors.append((role, subrole, description, classes))
            if role == "AXWebArea" || role == "AXWindow" || role == "AXApplication" {
                reachedRoot = true
                break
            }
            current = elementAttribute(element, "AXParent")
        }
        if T3CodeChat.isTerminalFocus(ancestors: ancestors) { return .terminal }
        return reachedRoot ? .chat : .unreadable
    }

    // MARK: - Low-Level AX Attribute Helpers

    private func rawAttribute(_ element: AXUIElement, _ name: String) -> Any? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let raw = rawAttribute(element, name) else { return nil }
        let cf = raw as CFTypeRef
        guard CFGetTypeID(cf) == AXUIElementGetTypeID() else { return nil }
        return (cf as! AXUIElement)
    }

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        rawAttribute(element, name) as? String
    }

    private func urlString(of element: AXUIElement) -> String? {
        guard let raw = rawAttribute(element, "AXURL") else { return nil }
        if let url = raw as? URL { return url.absoluteString }
        if let str = raw as? String { return str }
        return nil
    }

    private func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool? {
        guard let raw = rawAttribute(element, name) else { return nil }
        if let bool = raw as? Bool { return bool }
        if let num = raw as? NSNumber { return num.boolValue }
        return nil
    }

    private func intAttribute(_ element: AXUIElement, _ name: String) -> Int? {
        guard let raw = rawAttribute(element, name) else { return nil }
        if let num = raw as? NSNumber { return num.intValue }
        return nil
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        (rawAttribute(element, "AXChildren") as? [AXUIElement]) ?? []
    }

    private func supportsAction(_ element: AXUIElement, action: String) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let list = names as? [String] else { return false }
        return list.contains(action)
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
#endif
