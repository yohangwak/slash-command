import AppKit
import ServiceManagement
import SlashCommandCore
import SwiftUI

/// The models and efforts selectable for each agent. Only suggestions for the edit window; a model can also be typed in.
struct AgentCatalog {
    var codexModels: [String]
    var codexEffortsBySlug: [String: [String]] = [:]
    var grokModels: [String]
    var grokDisplayNames: [String] = []
    /// The Antigravity list saved by Refresh Model Lists (`ModelLists`); the built-in list below is used before the first refresh.
    var refreshed: [Agent: [String]] = [:]

    /// Claude Code's aliases first (each always means the newest model of that family, so they never go out of date), then the same models
    /// by full name, which stay on that version, then the previous Opus and Sonnet for a preset that should stay on them.
    static let claudeModels = ClaudeModels.aliases.map(\.alias) + ClaudeModels.aliases.map(\.model) + ["claude-opus-5-5", "claude-sonnet-5-5"]
    /// Antigravity keeps no model list on disk; until Refresh Model Lists is pressed, these are shown (`agy models`, checked 2026-12-28).
    /// A model that is not in the menu can still be typed in. The first entry is what Add Agent puts in.
    static let antigravityModels = ["Gemini Neon", "Gemini Carbon", "Gemini Helium", "Gemini Hydrogen", "Orchestrator", "Claude Opus 5.5", "Claude Sonnet 5.5"]

    /// The codex and grok lists are read from what those tools keep on disk (empty if there is none); Antigravity from the saved refresh.
    static func load() -> AgentCatalog {
        let codex = (try? CodexModels.load().listed) ?? []
        var seenCodex: Set<String> = []
        let pickableCodex = Array(codex.prefix(9)).filter { seenCodex.insert($0.slug.lowercased()).inserted }
        let codexEfforts = Dictionary(pickableCodex.map { ($0.slug.lowercased(), $0.efforts) }, uniquingKeysWith: { first, _ in first })
        let grok = GrokModels.load().models
        return AgentCatalog(codexModels: pickableCodex.map(\.slug),
                            codexEffortsBySlug: codexEfforts,
                            grokModels: grok.map(\.id),
                            grokDisplayNames: grok.map(\.name),
                            refreshed: ModelLists.load())
    }

    /// Antigravity's `agy models` lists `Orchestrator (Neon)` / `(Carbon)` / `(Argon)` for `--model`, while the interactive `/model` picker has one `Orchestrator` row.
    /// Collapse parenthesized Orchestrator variants to `Orchestrator` in Settings so every menu item is pickable in a terminal session.
    private static func antigravityMenuModels(_ list: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for name in list {
            let collapsed = name.lowercased().hasPrefix("orchestrator (") && name.hasSuffix(")") ? "Orchestrator" : name
            let key = String(collapsed.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
            if !key.isEmpty, seen.insert(key).inserted { result.append(collapsed) }
        }
        return result
    }

    func models(for agent: Agent) -> [String] {
        switch agent {
        case .claude: return AgentCatalog.claudeModels
        case .codex: return codexModels
        case .grok: return grokModels
        case .antigravity: return refreshed[.antigravity].map(AgentCatalog.antigravityMenuModels) ?? AgentCatalog.antigravityModels
        case .opencode: return []
        }
    }

    func efforts(for agent: Agent, model: String) -> [String] {
        if agent == .codex, let known = codexEffortsBySlug[model.trimmingCharacters(in: .whitespaces).lowercased()], !known.isEmpty {
            return known
        }
        return AgentCatalog.efforts(for: agent)
    }

    /// Whether `model` is present in the agent's current model list. nil when there is no authoritative list to check against (OpenCode, or uninstalled Codex/Grok, or Claude custom ids).
    func isKnown(agent: Agent, model: String) -> Bool? {
        let trimmed = model.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        func norm(_ text: String) -> String {
            String(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        }
        switch agent {
        case .claude, .opencode:
            return nil
        case .codex:
            guard !codexModels.isEmpty else { return nil }
            return codexModels.contains { $0.lowercased() == trimmed.lowercased() }
        case .grok:
            guard !grokModels.isEmpty else { return nil }
            let lower = trimmed.lowercased()
            return grokModels.contains { $0.lowercased() == lower } || grokDisplayNames.contains { $0.lowercased() == lower }
        case .antigravity:
            guard let raw = refreshed[.antigravity], !raw.isEmpty else { return nil }
            let list = AgentCatalog.antigravityMenuModels(raw)
            let wanted = norm(trimmed)
            return list.contains {
                let candidate = norm($0)
                return candidate == wanted || AgyScreen.renamedModelAliases[wanted] == candidate
            }
        }
    }

    static func efforts(for agent: Agent) -> [String] {
        switch agent {
        case .claude: return ["low", "medium", "high", "xhigh", "max"]
        case .codex: return ["low", "medium", "high", "xhigh", "max", "ultra"]
        case .grok: return ["low", "medium", "high", "xhigh"]
        case .antigravity: return ["low", "medium", "high", "xhigh"]
        case .opencode: return ["Default", "low", "medium", "high", "max"]
        }
    }

    /// The text of a row in the model menu. A Claude Code alias says that it follows the newest model and which one that is now;
    /// a full name says which version it stays on.
    static func menuLabel(agent: Agent, model: String) -> String {
        guard agent == .claude, let version = ClaudeModels.versionName(model) else { return model }
        if ClaudeModels.aliases.contains(where: { $0.alias == model }) {
            return "\(model) — " + loc("always the newest %@ (%@ when this version of Slash Command was made)",
                                       model.prefix(1).uppercased() + model.dropFirst(), version)
        }
        return "\(model) — " + loc("%@, stays on this version", version)
    }

    /// The model in the collapsed line of a preset: a Claude Code alias also names the model it meant when this version of the app was made
    /// (`opus (Opus 5.5)`). An older Claude Code may still mean an older one; the line's help says so.
    static func summaryName(agent: Agent, model: String) -> String {
        let alias = model.trimmingCharacters(in: .whitespaces).lowercased()
        guard agent == .claude, ClaudeModels.aliases.contains(where: { $0.alias == alias }),
              let version = ClaudeModels.versionName(model) else { return model }
        return "\(model) (\(version))"
    }

    /// The first value when an agent is newly added to a preset. Antigravity starts on the built-in first entry.
    func starter(for agent: Agent) -> AgentPreset {
        switch agent {
        case .claude: return AgentPreset(model: "opus", effort: "high")
        case .antigravity: return AgentPreset(model: AgentCatalog.antigravityModels[0], effort: "high")
        default: return AgentPreset(model: models(for: agent).first ?? "", effort: "high")
        }
    }
}

/// Which shortcut slot is currently capturing a new key combination in Settings.
enum ShortcutTarget: Equatable, Hashable {
    case slot(UUID)
    case effortUp
    case effortDown
}

/// One preset for the edit window.
struct EditableSlot: Identifiable {
    let id = UUID()
    var name: String
    var shortcut: Hotkey?
    /// Preserved raw JSON when the file had an unsupported/malformed shortcut; cleared only when the user edits or resets this shortcut.
    var preservedShortcut: JSONValue?
    var presets: [Agent: AgentPreset]
    /// Keys the edit window does not know; they are handed back unchanged on save.
    private let extra: [String: JSONValue]

    init(_ slot: Slot) {
        name = slot.name
        shortcut = slot.shortcut
        preservedShortcut = slot.preservedShortcut
        presets = slot.presets
        extra = slot.extra
    }

    /// Raw shape without trimming, used to detect whether the user actually edited anything since loading.
    var rawSlot: Slot {
        var made = Slot(name: name, shortcut: shortcut)
        made.preservedShortcut = shortcut == nil ? preservedShortcut : nil
        made.extra = extra
        made.presets = presets
        return made
    }

    /// The shape to save: leading and trailing blanks are trimmed from the name and model.
    var slot: Slot {
        var made = Slot(name: name.trimmingCharacters(in: .whitespaces), shortcut: shortcut)
        made.preservedShortcut = shortcut == nil ? preservedShortcut : nil
        made.extra = extra
        for (agent, preset) in presets {
            var trimmed = preset
            trimmed.model = preset.model.trimmingCharacters(in: .whitespaces)
            made.presets[agent] = trimmed
        }
        return made
    }
}

final class SettingsModel: ObservableObject {
    @Published var slots: [EditableSlot] = []
    /// The presets, laid out for display.
    @Published var expanded: Set<UUID> = []
    @Published var keepDefaults = true
    @Published var acceptSwitchPrompt = true
    @Published var successNotice = false
    @Published var effortKeys = true
    @Published var effortUpShortcut: Hotkey?
    @Published var effortDownShortcut: Hotkey?
    @Published var modifiers: Set<String> = Set(SlashCommandConfig.defaultModifiers)
    @Published var recordingTarget: ShortcutTarget?
    @Published var message = ""
    @Published var messageIsError = false
    /// Action IDs whose registered shortcut failed because another app holds it (`HotKeyCenter.lastFailed`).
    @Published var externalConflictActionIDs: Set<Int> = []
    /// Why the preset file could not be read. Saving is blocked in that case: saving an empty screen would overwrite that file.
    @Published var loadError: String?
    @Published var launchAtLogin = false
    /// True while Report a Problem asks the agents for their versions (a second or two at most).
    @Published var preparingReport = false
    /// True while Check for Updates asks GitHub for the latest release tag.
    @Published var checkingUpdates = false
    /// Outcome of the last manual Check for Updates, shown under Version in About.
    @Published var updateStatus = ""
    @Published var availableReleaseURL: URL?

    let store: ConfigStore
    let onSaved: () -> Void
    let onRecordingChanged: (Bool) -> Void
    @Published private(set) var catalog: AgentCatalog
    /// True while Refresh Model Lists runs the agents' list commands (a few seconds).
    @Published var refreshingModels = false
    /// What the last Refresh Model Lists found, shown under its button.
    @Published var modelListStatus = ""
    /// What is on disk. If it differs from the screen, there are "unsaved changes".
    private var saved: SlashCommandConfig?
    private var preservedEffortUpShortcut: JSONValue?
    private var preservedEffortDownShortcut: JSONValue?
    private var keyMonitor: Any?

    init(store: ConfigStore, catalog: AgentCatalog = .load(), onSaved: @escaping () -> Void, onRecordingChanged: @escaping (Bool) -> Void = { _ in }) {
        self.store = store
        self.catalog = catalog
        self.onSaved = onSaved
        self.onRecordingChanged = onRecordingChanged
        reload()
    }

    deinit {
        stopRecording()
    }

    var symbols: String {
        SlashCommandConfig(modifiers: SlashCommandConfig.knownModifiers.filter(modifiers.contains), slots: []).modifierSymbols
    }

    private var orderedModifiers: [String] {
        SlashCommandConfig.knownModifiers.filter(modifiers.contains)
    }

    /// The settings built from the screen. Values the edit window does not know (`version` and keys this version does not know) keep what was read.
    var draft: SlashCommandConfig {
        var made = SlashCommandConfig(version: saved?.version ?? 1,
                                      keepDefaults: keepDefaults,
                                      acceptSwitchPrompt: acceptSwitchPrompt,
                                      successNotice: successNotice,
                                      effortKeys: effortKeys,
                                      effortUpShortcut: effortUpShortcut,
                                      effortDownShortcut: effortDownShortcut,
                                      modifiers: orderedModifiers,
                                      slots: slots.map(\.slot))
        made.preservedEffortUpShortcut = effortUpShortcut == nil ? preservedEffortUpShortcut : nil
        made.preservedEffortDownShortcut = effortDownShortcut == nil ? preservedEffortDownShortcut : nil
        made.extra = saved?.extra ?? [:]
        return made
    }

    func effectiveShortcut(forSlotIndex index: Int) -> Hotkey {
        draft.effectiveShortcut(forSlot: index)
    }

    var effectiveEffortUpShortcut: Hotkey { draft.effectiveEffortUpShortcut }
    var effectiveEffortDownShortcut: Hotkey { draft.effectiveEffortDownShortcut }

    var conflictingActionIDs: Set<Int> {
        Set(draft.duplicateShortcuts().flatMap(\.ids))
    }

    var savedUnknownKeyWarning: String? {
        saved?.unknownKeyWarning
    }

    /// Un-trimmed snapshot of current edits for exact dirty detection against what was loaded from disk.
    private var rawDraft: SlashCommandConfig {
        var made = SlashCommandConfig(version: saved?.version ?? 1,
                                      keepDefaults: keepDefaults,
                                      acceptSwitchPrompt: acceptSwitchPrompt,
                                      successNotice: successNotice,
                                      effortKeys: effortKeys,
                                      effortUpShortcut: effortUpShortcut,
                                      effortDownShortcut: effortDownShortcut,
                                      modifiers: orderedModifiers,
                                      slots: slots.map(\.rawSlot))
        made.preservedEffortUpShortcut = effortUpShortcut == nil ? preservedEffortUpShortcut : nil
        made.preservedEffortDownShortcut = effortDownShortcut == nil ? preservedEffortDownShortcut : nil
        made.extra = saved?.extra ?? [:]
        return made
    }

    var isDirty: Bool {
        guard let saved else { return false }
        return rawDraft != saved
    }

    var canSave: Bool { loadError == nil && isDirty }

    func reload() {
        stopRecording()
        catalog = AgentCatalog.load()
        do {
            let config = try store.load()
            saved = config
            slots = config.slots.map(EditableSlot.init)
            keepDefaults = config.keepDefaults
            acceptSwitchPrompt = config.acceptSwitchPrompt
            successNotice = config.successNotice
            effortKeys = config.effortKeys
            effortUpShortcut = config.effortUpShortcut
            effortDownShortcut = config.effortDownShortcut
            preservedEffortUpShortcut = config.preservedEffortUpShortcut
            preservedEffortDownShortcut = config.preservedEffortDownShortcut
            modifiers = Set(config.modifiers)
            expanded = slots.count == 1 ? Set(slots.map(\.id)) : []
            loadError = nil
            say("")
        } catch {
            saved = nil
            loadError = "\(error)"
        }
        refreshLaunchAtLogin()
    }

    func refreshCatalog() {
        catalog = AgentCatalog.load()
    }

    private func say(_ text: String, error: Bool = false) {
        message = text
        messageIsError = error
        if error, !text.isEmpty {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    func toggleRecording(_ target: ShortcutTarget) {
        if recordingTarget == target {
            stopRecording()
        } else {
            startRecording(target)
        }
    }

    private func startRecording(_ target: ShortcutTarget) {
        let wasRecording = recordingTarget != nil
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        recordingTarget = target
        if !wasRecording { onRecordingChanged(true) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let active = self.recordingTarget else { return event }
            return self.handleRecordedKey(event, for: active) ? nil : event
        }
    }

    func stopRecording() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        guard recordingTarget != nil else { return }
        recordingTarget = nil
        onRecordingChanged(false)
    }

    private func handleRecordedKey(_ event: NSEvent, for target: ShortcutTarget) -> Bool {
        if event.isARepeat { return true }
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        // Esc cancels recording without changing anything.
        if event.keyCode == 53, flags.isEmpty {
            stopRecording()
            return true
        }
        // Delete / Forward Delete resets this shortcut back to its default.
        if (event.keyCode == 51 || event.keyCode == 117), flags.isEmpty {
            assignShortcut(nil, to: target)
            say("")
            stopRecording()
            return true
        }
        var mods: [String] = []
        if flags.contains(.control) { mods.append("control") }
        if flags.contains(.option) { mods.append("option") }
        if flags.contains(.shift) { mods.append("shift") }
        if flags.contains(.command) { mods.append("command") }
        guard SlashCommandConfig.modifiersAreUsable(mods) else {
            say(loc("Pick Control, Option or Command for the shortcut. Shift alone would take over typing in the terminal."), error: true)
            return true
        }
        guard let key = HotkeyKey.carbon(UInt32(event.keyCode)) else {
            say(loc("That key cannot be used for a shortcut. Use a letter, number, symbol or F1–F12."), error: true)
            return true
        }
        if Hotkey.isControlLetterOnly(key: key, modifiers: mods) {
            say(loc("Control with a letter alone is reserved for terminal control keys (like ⌃C or ⌃Z). Add Option, Command or Shift."), error: true)
            return true
        }
        assignShortcut(Hotkey(key: key.name, modifiers: mods), to: target)
        say("")
        stopRecording()
        return true
    }

    func assignShortcut(_ hotkey: Hotkey?, to target: ShortcutTarget) {
        let baseMods = orderedModifiers
        switch target {
        case .slot(let id):
            guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
            let defaultHotkey = Hotkey(key: String(index + 1), modifiers: baseMods)
            slots[index].shortcut = (hotkey == defaultHotkey) ? nil : hotkey
            slots[index].preservedShortcut = nil
        case .effortUp:
            let defaultHotkey = Hotkey(key: "=", modifiers: baseMods)
            effortUpShortcut = (hotkey == defaultHotkey) ? nil : hotkey
            preservedEffortUpShortcut = nil
        case .effortDown:
            let defaultHotkey = Hotkey(key: "-", modifiers: baseMods)
            effortDownShortcut = (hotkey == defaultHotkey) ? nil : hotkey
            preservedEffortDownShortcut = nil
        }
    }

    func resetShortcut(for target: ShortcutTarget) {
        assignShortcut(nil, to: target)
        stopRecording()
    }

    func add() {
        guard slots.count < SlashCommandConfig.maxSlots else { return }
        let slot = EditableSlot(Slot(claude: catalog.starter(for: .claude)))
        slots.append(slot)
        expanded.insert(slot.id)
    }

    func delete(_ id: UUID) {
        if recordingTarget == .slot(id) { stopRecording() }
        slots.removeAll { $0.id == id }
        expanded.remove(id)
    }

    func move(_ id: UUID, by delta: Int) {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard slots.indices.contains(target) else { return }
        slots.swapAt(index, target)
    }

    /// The binding that points at that preset. Updates that arrive late after a delete are dropped (binding by position would go out of range on delete).
    func binding(for id: UUID, fallback: EditableSlot) -> Binding<EditableSlot> {
        Binding(get: { [weak self] in self?.slots.first { $0.id == id } ?? fallback },
                set: { [weak self] value in
                    guard let self, let index = self.slots.firstIndex(where: { $0.id == id }) else { return }
                    self.slots[index] = value
                })
    }

    @discardableResult
    func save() -> Bool {
        stopRecording()
        guard loadError == nil else { return false }
        for (index, slot) in slots.enumerated() {
            for agent in Agent.allCases {
                guard let preset = slot.presets[agent] else { continue }
                if preset.model.trimmingCharacters(in: .whitespaces).isEmpty {
                    expanded.insert(slot.id)
                    say(loc("Preset %@: enter a model for %@.", index + 1, agent.displayName), error: true)
                    return false
                }
                let invalid = [preset.model, preset.effort].contains { value in
                    value.unicodeScalars.contains { $0.value <= 0x1F || $0.value == 0x7F || (0x80...0x9F).contains($0.value) || $0 == "\\" }
                }
                if invalid {
                    expanded.insert(slot.id)
                    say(loc("Preset %@: %@ cannot contain control characters or backslashes.", index + 1, agent.displayName), error: true)
                    return false
                }
            }
        }
        guard SlashCommandConfig.modifiersAreUsable(Array(modifiers)) else {
            say(loc("Pick Control, Option or Command for the shortcut. Shift alone would take over typing in the terminal."), error: true)
            return false
        }
        let config = draft
        let duplicates = config.duplicateShortcuts()
        if !duplicates.isEmpty {
            let list = duplicates.map { KeyboardLayoutLabel.macDisplay(for: $0.hotkey) }.joined(separator: ", ")
            say(loc("Two shortcuts use the same keys (%@). Change one before saving.", list), error: true)
            return false
        }
        do {
            try store.save(config)
            saved = config
            for index in slots.indices where index < config.slots.count {
                slots[index].name = config.slots[index].name
                slots[index].presets = config.slots[index].presets
            }
            say(loc("Saved"))
            onSaved()
            return true
        } catch {
            say(loc("Could not save: %@", error.localizedDescription), error: true)
            return false
        }
    }

    // MARK: Launch at login

    func refreshLaunchAtLogin() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
        } catch {
            say(loc("Could not change the login item: %@", error.localizedDescription), error: true)
        }
        refreshLaunchAtLogin()
    }
}

extension SettingsModel {
    /// Runs `agy models` in the background, saves what it printed and puts it in the Antigravity model menu.
    /// Only on this button: that command asks the agent's own service, signed in as the person (no prompt, no model run).
    func refreshModelLists() {
        guard !refreshingModels else { return }
        refreshingModels = true
        modelListStatus = ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcomes = ModelLists.ask()
            let saved = Result { try ModelLists.save(outcomes) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshingModels = false
                self.catalog = AgentCatalog.load()
                if case .success(let lists) = saved { self.catalog.refreshed = lists }
                var parts: [String] = []
                for agent in ModelLists.agents {
                    switch outcomes[agent] {
                    case .names(let names)?: parts.append(loc("%@: %@ models", agent.displayName, String(names.count)))
                    case .notInstalled?: parts.append(loc("%@: not installed", agent.displayName))
                    case .failed(let reason)?: parts.append(loc("%@: could not read its list (%@)", agent.displayName, reason))
                    case nil: break
                    }
                }
                if case .failure(let error) = saved { parts.append(loc("Could not save the model lists: %@", error.localizedDescription)) }
                self.modelListStatus = parts.joined(separator: " · ")
            }
        }
    }

    func reportProblem() {
        guard !preparingReport else { return }
        preparingReport = true
        ProblemReport.open { [weak self] in self?.preparingReport = false }
    }

    func checkForUpdates() {
        guard !checkingUpdates else { return }
        checkingUpdates = true
        updateStatus = ""
        availableReleaseURL = nil
        UpdateCheck.fetchLatest { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingUpdates = false
                switch status {
                case .updateAvailable(_, let latest):
                    self.updateStatus = loc("Slash Command %@ is available.", latest.version)
                    self.availableReleaseURL = latest.url
                case .upToDate(let current):
                    self.updateStatus = loc("Slash Command %@ is the newest version.", current)
                case .failed(let reason):
                    self.updateStatus = loc("Could not check for updates: %@", reason)
                }
            }
        }
    }
}

extension Log {
    /// Selects the log file in Finder, or opens its folder when nothing has been written yet.
    static func reveal() {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let folder = url.deletingLastPathComponent()
            NSWorkspace.shared.open(FileManager.default.fileExists(atPath: folder.path) ? folder : FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs"))
        }
    }
}

/// Report a Problem: opens a new GitHub issue in the browser with the versions filled in. The menu and Settings both use it.
/// The address holds only version numbers (see `ProjectLinks`); the person reads the form before submitting it.
enum ProblemReport {
    static func open(then done: @escaping () -> Void = {}) {
        DispatchQueue.global(qos: .userInitiated).async {
            let url = ProjectLinks.bugReport(appVersion: ProjectLinks.appVersion,
                                             system: ProjectLinks.systemDescription,
                                             agents: ProjectLinks.agentSummary(ProjectLinks.installedAgentVersions()))
            DispatchQueue.main.async {
                NSWorkspace.shared.open(url)
                done()
            }
        }
    }
}

/// Launch at login. The menu, the edit window and the command line use the same rules.
enum LoginItem {
    /// "Awaiting approval" also counts as registered. Registering again changes nothing, so in that case it opens the Login Items pane of System Settings.
    static func set(_ on: Bool) throws {
        let service = SMAppService.mainApp
        if on {
            if service.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
            } else if service.status != .enabled {
                try service.register()
            }
        } else if service.status == .enabled || service.status == .requiresApproval {
            try service.unregister()
        }
    }
}

extension Color {
    // System secondary text can fall below 4.5:1 on the light grouped form background.
    static let settingsDetail = Color.primary.opacity(0.78)
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var permissions: PermissionsModel

    var body: some View {
        VStack(spacing: 0) {
            Form {
                PermissionsSection(model: permissions)
                presets
                shortcut
                behavior
                general
                about
            }
            .formStyle(.grouped)
            Divider()
            footer
        }
        .frame(width: 620)
        .frame(minHeight: 420, idealHeight: 720)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var presets: some View {
        Section {
            if let problem = model.loadError {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(loc("The presets file could not be read.")).foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    Text(problem).font(.callout).foregroundStyle(Color.settingsDetail).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(loc("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([model.store.url]) }
                        Button(loc("Read Again")) { model.reload() }
                    }
                }
                .padding(.vertical, 4)
            } else {
                if let warningText = model.savedUnknownKeyWarning {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        Text(warningText).font(.callout).foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(loc("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([model.store.url]) }
                    }
                    .padding(.vertical, 2)
                }
                ForEach(Array(model.slots.enumerated()), id: \.element.id) { index, slot in
                    PresetRow(shortcut: KeyboardLayoutLabel.macDisplay(for: model.effectiveShortcut(forSlotIndex: index)),
                              isCustomShortcut: slot.shortcut != nil,
                              isRecordingShortcut: model.recordingTarget == .slot(slot.id),
                              hasShortcutConflict: model.conflictingActionIDs.contains(index + 1),
                              isTakenByAnotherApp: model.externalConflictActionIDs.contains(index + 1),
                              onToggleRecordShortcut: { model.toggleRecording(.slot(slot.id)) },
                              onResetShortcut: { model.resetShortcut(for: .slot(slot.id)) },
                              slot: model.binding(for: slot.id, fallback: slot),
                              isExpanded: Binding(get: { model.expanded.contains(slot.id) },
                                                  set: { open in if open { model.expanded.insert(slot.id) } else { model.expanded.remove(slot.id) } }),
                              catalog: model.catalog,
                              canMoveUp: index > 0,
                              canMoveDown: index + 1 < model.slots.count,
                              onMoveUp: { model.move(slot.id, by: -1) },
                              onMoveDown: { model.move(slot.id, by: 1) },
                              onDelete: { model.delete(slot.id) })
                }
                HStack {
                    Button { model.add() } label: { Label(loc("Add Preset"), systemImage: "plus") }
                        .disabled(model.slots.count >= SlashCommandConfig.maxSlots)
                    Spacer()
                    Button(model.refreshingModels ? loc("Refreshing…") : loc("Refresh Antigravity Models")) { model.refreshModelLists() }
                        .disabled(model.refreshingModels)
                        .help(loc("Runs agy models on this computer and puts its models in the Antigravity menu. That command asks its own service, signed in as you; no prompt is sent."))
                }
                if !model.modelListStatus.isEmpty {
                    Text(model.modelListStatus).font(.caption).foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text(loc("Presets"))
        } footer: {
            Text(loc("In a supported terminal, press %@ and a number, or click a shortcut badge to customize it. The preset goes to whichever agent is running in the frontmost session; a preset does nothing for agents it has no entry for.", model.symbols))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Color.settingsDetail)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var shortcut: some View {
        Section {
            LabeledContent(loc("Modifier keys")) {
                HStack(spacing: 6) {
                    ForEach([("control", "⌃"), ("option", "⌥"), ("shift", "⇧"), ("command", "⌘")], id: \.0) { key, symbol in
                        let selected = model.modifiers.contains(key)
                        Button {
                            if selected { model.modifiers.remove(key) } else { model.modifiers.insert(key) }
                        } label: {
                            Text(symbol)
                                .font(.system(.body, design: .rounded).weight(selected ? .semibold : .regular))
                                .frame(minWidth: 28, minHeight: 24)
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Color.primary.opacity(0.06)))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .help(key.capitalized)
                        .accessibilityLabel(Text(key.capitalized))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    Text(loc("+ number")).foregroundStyle(Color.settingsDetail)
                }
            }
            Toggle(loc("Change effort with shortcuts"), isOn: Binding(
                get: { model.effortKeys },
                set: { on in
                    model.effortKeys = on
                    if !on, model.recordingTarget == .effortUp || model.recordingTarget == .effortDown {
                        model.stopRecording()
                    }
                }))
            if model.effortKeys {
                LabeledContent(loc("Raise Effort")) {
                    ShortcutRecorderButton(
                        text: KeyboardLayoutLabel.macDisplay(for: model.effectiveEffortUpShortcut),
                        isCustom: model.effortUpShortcut != nil,
                        isRecording: model.recordingTarget == .effortUp,
                        hasConflict: model.conflictingActionIDs.contains(SlashCommandConfig.effortUpID),
                        isTakenByAnotherApp: model.externalConflictActionIDs.contains(SlashCommandConfig.effortUpID),
                        onToggleRecord: { model.toggleRecording(.effortUp) },
                        onReset: { model.resetShortcut(for: .effortUp) })
                }
                LabeledContent(loc("Lower Effort")) {
                    ShortcutRecorderButton(
                        text: KeyboardLayoutLabel.macDisplay(for: model.effectiveEffortDownShortcut),
                        isCustom: model.effortDownShortcut != nil,
                        isRecording: model.recordingTarget == .effortDown,
                        hasConflict: model.conflictingActionIDs.contains(SlashCommandConfig.effortDownID),
                        isTakenByAnotherApp: model.externalConflictActionIDs.contains(SlashCommandConfig.effortDownID),
                        onToggleRecord: { model.toggleRecording(.effortDown) },
                        onReset: { model.resetShortcut(for: .effortDown) })
                }
            }
        } header: {
            Text(loc("Shortcut"))
        } footer: {
            Text(loc("The shortcuts are taken only while a supported terminal is in front. Other apps keep these keys. Click any shortcut badge to change it; press Esc to cancel or Delete to reset."))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Color.settingsDetail)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var behavior: some View {
        Section {
            Toggle(isOn: $model.keepDefaults) {
                described(loc("Change this session only"),
                          loc("The default for new sessions stays as it is. Agents that always save the choice as their default get that default put back after the switch."))
            }
            Toggle(isOn: $model.acceptSwitchPrompt) {
                described(loc("Accept Claude Code's confirmation automatically"),
                          loc("Right after a reply, Claude Code asks again before changing the model or effort (it re-reads the conversation). Slash Command presses Enter only when that prompt asks about the value you chose."))
            }
            Toggle(isOn: $model.successNotice) {
                described(loc("Show a notice after each switch"),
                          loc("When off, a notice appears only when a switch is refused, fails, needs your answer, has nothing to change or comes with a warning. The agent's own screen shows the new model either way."))
            }
        } header: {
            Text(loc("Behavior"))
        }
    }

    /// The name of the switch and the description under it.
    private func described(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(Color.settingsDetail).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var general: some View {
        Section {
            Toggle(loc("Open at login"), isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
            LabeledContent(loc("Presets file")) {
                HStack(spacing: 8) {
                    Text((model.store.url.path as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(Color.settingsDetail).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Button(loc("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([model.store.url]) }
                }
            }
            LabeledContent(loc("Log file")) {
                HStack(spacing: 8) {
                    Text((Log.url.path as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(Color.settingsDetail).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Button(loc("Show in Finder")) { Log.reveal() }
                }
            }
        } header: {
            Text(loc("General"))
        }
    }

    private var about: some View {
        Section {
            LabeledContent(loc("Version")) {
                HStack(spacing: 8) {
                    Text(ProjectLinks.appVersion).foregroundStyle(Color.settingsDetail).textSelection(.enabled)
                    Button(model.checkingUpdates ? loc("Checking…") : loc("Check for Updates…")) { model.checkForUpdates() }
                        .disabled(model.checkingUpdates)
                        .help(loc("Checks GitHub for the newest release tag. Only runs when you press this button."))
                }
            }
            if !model.updateStatus.isEmpty {
                HStack(spacing: 8) {
                    Text(model.updateStatus).font(.caption).foregroundStyle(Color.settingsDetail)
                        .fixedSize(horizontal: false, vertical: true)
                    if let releaseURL = model.availableReleaseURL {
                        Spacer(minLength: 4)
                        Button(loc("Open Release Page")) { NSWorkspace.shared.open(releaseURL) }
                            .controlSize(.small)
                    }
                }
            }
            HStack(spacing: 8) {
                Button(model.preparingReport ? loc("Preparing…") : loc("Report a Problem…")) { model.reportProblem() }
                    .disabled(model.preparingReport)
                Button(loc("Questions and Ideas")) { NSWorkspace.shared.open(ProjectLinks.discussions) }
                Button(loc("Release Notes")) { NSWorkspace.shared.open(ProjectLinks.releases) }
            }
        } header: {
            Text(loc("About"))
        } footer: {
            Text(loc("Report a Problem opens a new issue on GitHub in your browser, with the versions of Slash Command, macOS and your agents filled in. GitHub receives those version numbers in the page address when it opens; the issue is posted only when you submit the form. Report a security problem privately instead (see SECURITY.md)."))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Color.settingsDetail)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !model.message.isEmpty, model.messageIsError || !model.isDirty {
                Label {
                    Text(model.message).foregroundStyle(model.messageIsError ? Color.primary : Color.settingsDetail)
                } icon: {
                    Image(systemName: model.messageIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(model.messageIsError ? Color.orange : Color.secondary)
                }
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .help(model.message)
            } else if model.isDirty {
                Text(loc("Unsaved changes")).foregroundStyle(Color.settingsDetail)
            }
            Spacer()
            Button(loc("Revert")) { model.reload() }.disabled(!model.isDirty)
            Button(loc("Save")) { model.save() }.keyboardShortcut(.defaultAction).disabled(!model.canSave)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// Clickable hotkey badge (`⌥⌘1`) that captures a new key combination when clicked, with a reset button when customized.
private struct ShortcutRecorderButton: View {
    let text: String
    let isCustom: Bool
    let isRecording: Bool
    let hasConflict: Bool
    var isTakenByAnotherApp: Bool = false
    let onToggleRecord: () -> Void
    let onReset: () -> Void
    @State private var hovering = false

    private var backgroundFill: Color {
        if isRecording { return Color.accentColor.opacity(0.16) }
        if hasConflict || isTakenByAnotherApp { return Color.orange.opacity(0.16) }
        if hovering { return Color.accentColor.opacity(0.12) }
        if isCustom { return Color.accentColor.opacity(0.08) }
        return Color.primary.opacity(0.08)
    }

    private var borderStroke: Color {
        if isRecording { return Color.accentColor }
        if hasConflict || isTakenByAnotherApp { return Color.orange }
        if hovering { return Color.accentColor.opacity(0.65) }
        if isCustom { return Color.accentColor.opacity(0.45) }
        return Color.primary.opacity(0.15)
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onToggleRecord) {
                Text(isRecording ? loc("Press keys…") : text)
                    .font(.system(.callout, design: .rounded).weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(isRecording ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(backgroundFill))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(borderStroke, lineWidth: isRecording || hasConflict || isTakenByAnotherApp ? 1.5 : 1))
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .help(isRecording ? loc("Press the new shortcut, Esc to cancel, or Delete to reset.") : loc("Click to change shortcut"))
            .accessibilityLabel(Text(isRecording ? loc("Recording shortcut") : loc("Shortcut %@ — click to change", text)))
            if isTakenByAnotherApp && !isRecording {
                Text(loc("In use by another app"))
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            if isCustom && !isRecording {
                Button(action: onReset) {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.caption2)
                        .foregroundStyle(Color.settingsDetail)
                        .frame(minWidth: 24, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(loc("Reset to default shortcut"))
                .accessibilityLabel(Text(loc("Reset to default shortcut")))
            }
        }
    }
}

/// One preset. Collapsed it is one line (hotkey · name or summary); expanded it shows the model and effort per agent.
private struct PresetRow: View {
    let shortcut: String
    let isCustomShortcut: Bool
    let isRecordingShortcut: Bool
    let hasShortcutConflict: Bool
    var isTakenByAnotherApp: Bool = false
    let onToggleRecordShortcut: () -> Void
    let onResetShortcut: () -> Void
    @Binding var slot: EditableSlot
    @Binding var isExpanded: Bool
    let catalog: AgentCatalog
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    private var agents: [Agent] { Agent.allCases.filter { slot.presets[$0] != nil } }
    private var missing: [Agent] { Agent.allCases.filter { slot.presets[$0] == nil } }

    /// Summary of the collapsed line: `Claude Code opus (Opus 5.5) · Codex gpt-6.2-astra · …`
    private var summary: String {
        let parts = agents.compactMap { agent in
            slot.presets[agent].map { "\(agent.displayName) \(AgentCatalog.summaryName(agent: agent, model: $0.model))" }
        }
        return parts.isEmpty ? loc("No agents set") : parts.joined(separator: "  ·  ")
    }

    /// The summary has a Claude Code alias with a version next to it, which the line's help explains.
    private var showsAliasVersion: Bool {
        slot.presets[.claude].map { AgentCatalog.summaryName(agent: .claude, model: $0.model) != $0.model } ?? false
    }

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("", text: $slot.name, prompt: Text(loc("Name (optional)")))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                    .accessibilityLabel(Text(loc("Name (optional)")))
                ForEach(agents, id: \.self) { agent in
                    let currentModel = slot.presets[agent]?.model ?? ""
                    AgentRow(agent: agent,
                             preset: Binding(get: { slot.presets[agent] ?? catalog.starter(for: agent) },
                                             set: { if slot.presets[agent] != nil { slot.presets[agent] = $0 } }),
                             models: catalog.models(for: agent),
                             efforts: catalog.efforts(for: agent, model: currentModel),
                             unlisted: catalog.isKnown(agent: agent, model: currentModel) == false,
                             onRemove: { slot.presets[agent] = nil })
                }
                HStack {
                    Menu {
                        ForEach(missing, id: \.self) { agent in
                            Button(agent.displayName) { slot.presets[agent] = catalog.starter(for: agent) }
                        }
                    } label: {
                        Label(loc("Add Agent"), systemImage: "plus")
                    }
                    .fixedSize()
                    .disabled(missing.isEmpty)
                    Spacer()
                    if canMoveUp || canMoveDown {
                        Button(action: onMoveUp) { Image(systemName: "arrow.up") }
                            .disabled(!canMoveUp)
                            .help(loc("Move preset up"))
                            .accessibilityLabel(Text(loc("Move preset up")))
                        Button(action: onMoveDown) { Image(systemName: "arrow.down") }
                            .disabled(!canMoveDown)
                            .help(loc("Move preset down"))
                            .accessibilityLabel(Text(loc("Move preset down")))
                    }
                    Button(role: .destructive, action: onDelete) { Label(loc("Delete Preset"), systemImage: "trash") }
                }
            }
            .padding(.vertical, 6)
        } label: {
            HStack(spacing: 10) {
                ShortcutRecorderButton(
                    text: shortcut,
                    isCustom: isCustomShortcut,
                    isRecording: isRecordingShortcut,
                    hasConflict: hasShortcutConflict,
                    isTakenByAnotherApp: isTakenByAnotherApp,
                    onToggleRecord: onToggleRecordShortcut,
                    onReset: onResetShortcut)
                HStack(spacing: 8) {
                    if !slot.name.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text(slot.name).fontWeight(.medium).lineLimit(1)
                    }
                    Text(summary).foregroundStyle(Color.settingsDetail).lineLimit(1).truncationMode(.tail)
                        .help(showsAliasVersion
                              ? summary + "\n" + loc("The version next to a Claude Code alias is the model it meant when this version of Slash Command was made. Claude Code itself moves to the newest model it knows.")
                              : summary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { isExpanded.toggle() }
            }
        }
    }
}

private struct AgentRow: View {
    let agent: Agent
    @Binding var preset: AgentPreset
    let models: [String]
    let efforts: [String]
    let unlisted: Bool
    let onRemove: () -> Void

    private var claudeAliasNote: String? {
        guard agent == .claude else { return nil }
        let alias = preset.model.trimmingCharacters(in: .whitespaces).lowercased()
        guard ClaudeModels.aliases.contains(where: { $0.alias == alias }),
              let version = ClaudeModels.versionName(alias) else { return nil }
        return loc("%@ — always the newest %@ (pick a full name from the menu to stay on one version)",
                   version, alias.prefix(1).uppercased() + alias.dropFirst())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(agent.displayName).frame(width: 96, alignment: .leading)
                VStack(alignment: .leading, spacing: 0) {
                    TextField("", text: $preset.model, prompt: Text(loc("Model")))
                        .textFieldStyle(.roundedBorder).labelsHidden()
                        .accessibilityLabel(Text(loc("%@ model", agent.displayName)))
                    // Keep single-line editing and Return to save. Show the full ID only if it won't fit.
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: preset.model).lineLimit(1).padding(.horizontal, 8)
                            .hidden().frame(height: 0)
                        Text(verbatim: preset.model).font(.caption).foregroundStyle(Color.settingsDetail)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled).padding(.top, 3)
                    }
                    .accessibilityHidden(true) // The text field already exposes the complete value.
                }
                if unlisted {
                    let unlistedText = agent == .antigravity
                        ? loc("'%@' is not in the current %@ model list. Pick one from the menu or press Refresh Antigravity Models.", preset.model, agent.displayName)
                        : loc("'%@' is not in the current %@ model list. Pick one from the menu.", preset.model, agent.displayName)
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(unlistedText)
                        .accessibilityLabel(Text(unlistedText))
                }
                Menu {
                    ForEach(models, id: \.self) { name in Button(AgentCatalog.menuLabel(agent: agent, model: name)) { preset.model = name } }
                } label: {
                    Image(systemName: "chevron.down")
                        .frame(minWidth: 24, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .disabled(models.isEmpty)
                .help(models.isEmpty ? loc("No model list for this agent. Type the name it shows on screen.") : loc("Choose a model"))
                .accessibilityLabel(Text(loc("Choose a %@ model", agent.displayName)))
                Picker(loc("Effort"), selection: $preset.effort) {
                    ForEach(efforts.contains(preset.effort) ? efforts : efforts + [preset.effort], id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden().frame(width: 104)
                .accessibilityLabel(Text(loc("%@ effort", agent.displayName)))
                Button(action: onRemove) {
                    Image(systemName: "minus.circle")
                        .frame(minWidth: 24, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .help(loc("Remove %@ from this preset", agent.displayName))
                .accessibilityLabel(Text(loc("Remove %@ from this preset", agent.displayName)))
            }
            if let claudeAliasNote {
                Text(claudeAliasNote)
                    .font(.caption)
                    .foregroundStyle(Color.settingsDetail)
                    .padding(.leading, 104)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: SettingsModel
    private let permissions = PermissionsModel()
    private var window: NSWindow?

    init(store: ConfigStore, onSaved: @escaping () -> Void, onRecordingChanged: @escaping (Bool) -> Void = { _ in }) {
        model = SettingsModel(store: store, onSaved: onSaved, onRecordingChanged: onRecordingChanged)
    }

    func updateExternalConflicts(_ ids: Set<Int>) {
        model.externalConflictActionIDs = ids
    }

    /// Confirm before closing when there are unsaved changes so pressing ⌘W or clicking the close button does not silently leave edits unsaved.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.isDirty else { return true }
        model.stopRecording()
        let alert = NSAlert()
        alert.messageText = loc("You have unsaved changes.")
        alert.informativeText = loc("Save your changes before closing Settings?")
        alert.addButton(withTitle: loc("Save"))
        // AppKit can infer Command-D from the title. Never add a shortcut to discard edits.
        alert.addButton(withTitle: loc("Don’t Save")).keyEquivalent = ""
        let cancel = alert.addButton(withTitle: loc("Cancel"))
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        alert.beginSheetModal(for: sender) { [weak self, weak sender] response in
            guard let self, let sender else { return }
            switch response {
            case .alertFirstButtonReturn:
                if self.model.save() { sender.close() }
            case .alertSecondButtonReturn:
                self.model.reload()
                sender.close()
            default:
                break
            }
        }
        return false
    }

    /// When the window closes, stop re-reading the permission state and end any shortcut recording.
    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
        permissions.stop()
    }

    func windowDidResignKey(_ notification: Notification) {
        model.stopRecording()
    }

    func present() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model, permissions: permissions)))
            window.title = loc("Slash Command Settings")
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            // Fix the width and let only the height change. The initial height fits the screen.
            let height = min(720, (NSScreen.main?.visibleFrame.height ?? 800) - 80)
            window.setContentSize(NSSize(width: 620, height: height))
            window.contentMinSize = NSSize(width: 620, height: 420)
            window.contentMaxSize = NSSize(width: 620, height: 10_000)
            window.center()
            // A menu bar app's window stays on the Space it was first shown on. With the terminal in full screen (its own Space), Settings… then
            // made the window come up on the desktop Space out of sight, and nothing seemed to happen (2026-11-28, Orca in full screen).
            // Bring it to the Space in front instead, over a full-screen app too.
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            self.window = window
        }
        // If there are unsaved edits, leave them: bringing the window up again does not erase them.
        if model.isDirty {
            model.refreshCatalog()
            model.refreshLaunchAtLogin()
        } else {
            model.reload()
        }
        permissions.start()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
