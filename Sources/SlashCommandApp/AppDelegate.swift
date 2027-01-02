import AppKit
import SlashCommandCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let store = ConfigStore()
    private let hotKeys = HotKeyCenter()
    private let hud = HUD()
    private let worker = DispatchQueue(label: "slashcommand.apply")
    private let detector = DispatchQueue(label: "slashcommand.detect")
    private let orcaPreparing = DispatchQueue(label: "slashcommand.orca-prepare", qos: .utility)
    /// The latest request to Orca (`prepareOrca`), and the Orca process that took one.
    private var orcaRequest = 0
    private var orcaPrepared: pid_t?
    /// Since when the screen has been usable — awake and unlocked — with no sleep or lock since; nil while it is not. Kept from the
    /// system's sleep, wake, lock and unlock notices, so a sleep between two looks is not missed (Pullfrog #65).
    private var screenUsableSince: Date?
    private var statusItem: NSStatusItem!
    private var settings: SettingsWindowController?
    private var busy = false
    /// While claude's "Switch model?" dialog waits for the user's Enter, the "Press Enter to confirm" notification stays (main thread only).
    private var awaitingConfirmation = false
    /// System Settings auto-open is limited to once per permission kind per launch so repeated presses don't steal terminal focus.
    private var permissionPromptGate = PermissionPromptGate()
    /// Delayed progress HUD work item (fires only when a switch takes > 0.4 s).
    private var progressWork: DispatchWorkItem?
    private var progressTarget: Target?
    private var progressShown = false
    /// Most recent switch attempt, shown as one line below the menu header.
    private var lastSwitch: LastSwitchRecord?
    /// Whether the once-per-launch shortcut conflict notice has already been shown.
    private var announcedHotKeyConflict = false
    /// The last preset-file error reported — the same error is not reported again each time you switch terminals.
    private var announcedConfigError: String?
    /// The last hotkey state logged — logged only when it changes.
    private var loggedHotKeys = ""
    /// True while the user is recording a shortcut in Settings, so pressing an existing hotkey captures it instead of triggering a switch.
    private var hotKeysSuspended = false
    /// The "last known" state of the Automation permission (bundle id -> state). A check can take arbitrarily long if the target app does not respond,
    /// so it is done off the main thread and the menu looks only at this value. An app not yet known is not in the table.
    private var automation: [String: Permissions.Automation] = [:]
    private let permissionQueue = DispatchQueue(label: "slashcommand.automation-check")
    private var checkingAutomation = false
    private var checkingUpdates = false
    private var pendingUpdateStatus: UpdateCheck.Status?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.retireOldLogs()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let icon = StatusIcon.image()
        icon.accessibilityDescription = loc("Slash Command")
        statusItem.button?.image = icon
        statusItem.button?.setAccessibilityLabel(loc("Slash Command"))
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        installMainMenu()

        hotKeys.onPress = { [weak self] id in
            switch id {
            case HotKeyCenter.effortUp:
                Log.write("hotkey effort up")
                self?.perform(.effort(up: true))
            case HotKeyCenter.effortDown:
                Log.write("hotkey effort down")
                self?.perform(.effort(up: false))
            default:
                Log.write("hotkey \(id)")
                self?.perform(.preset(id))
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(frontAppChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        watchScreen()
        refreshHotKeys()
        refreshAutomation()
        if let orca = NSRunningApplication.runningApplications(withBundleIdentifier: Detector.orcaBundleID).first {
            prepareOrca(pid: orca.processIdentifier)
        }
        if let t3 = NSRunningApplication.runningApplications(withBundleIdentifier: Detector.t3CodeBundleID).first {
            prepareT3Code(pid: t3.processIdentifier)
        }
        // The first time only: if Accessibility is off, first show the window that has the permission row (after that it is opened from the menu).
        if !Permissions.accessibility, !UserDefaults.standard.bool(forKey: "permissionsIntroShown") {
            UserDefaults.standard.set(true, forKey: "permissionsIntroShown")
            openSettings()
        } else if CommandLine.arguments.contains("--settings") {
            // `open -a "Slash Command" --args --settings` — starts with the settings window showing.
            openSettings()
        }
    }

    /// The app has no menu bar, so this menu is not visible. It must still exist for ⌘C, ⌘V, ⌘A, ⌘Z and ⌘W to work in the settings window's text fields
    /// (text fields receive these shortcuts from the main menu). ⌘Q is deliberately left out — quitting the app while trying to close the settings window would silently kill the hotkeys.
    private func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        appItem.submenu = NSMenu()
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = file
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    // MARK: - Hotkeys

    private func setHotKeysSuspended(_ suspended: Bool) {
        guard hotKeysSuspended != suspended else { return }
        hotKeysSuspended = suspended
        if suspended {
            hotKeys.unregister()
            if loggedHotKeys != "hotkeys suspended" {
                loggedHotKeys = "hotkeys suspended"
                Log.write("hotkeys suspended (recording shortcut)")
            }
        } else {
            refreshHotKeys()
        }
    }

    /// Grabs the hotkeys only while a supported terminal is frontmost — so the same combination in other apps is not intercepted.
    /// `front` is the app that just came to the front (as the notification reported it). Reading `frontmostApplication` inside the notification may still give the previous app.
    private func refreshHotKeys(front given: String? = nil) {
        if hotKeysSuspended {
            hotKeys.unregister()
            return
        }
        let front = given ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        var config: SlashCommandConfig?
        if Detector.supportedBundleIDs.contains(front) {
            do {
                config = try store.load()
                announcedConfigError = nil
            } catch {
                // If the file cannot be read, the hotkeys silently die — show it on screen once.
                let text = "\(error)"
                if announcedConfigError != text {
                    announcedConfigError = text
                    Log.write("presets unreadable: \(text)")
                    hud.show(loc("Shortcuts are off"), detail: loc("The presets file could not be read. Open Settings from the menu bar icon to see why."), seconds: 6)
                }
            }
        }
        let bindings = config?.resolvedBindings ?? []
        let active = !bindings.isEmpty
        let same = bindings == hotKeys.registeredBindings
        // If some key could not be grabbed because another app holds it, try again each time a terminal comes to the front.
        guard !same || (active && !hotKeys.failed.isEmpty) else { return }
        var state: String
        if active {
            hotKeys.register(bindings: bindings, retry: true)
            let listed = bindings.map { KeyboardLayoutLabel.macDisplay(for: $0.hotkey) }.joined(separator: ", ")
            let failedText = hotKeys.failed.isEmpty ? "" : " — taken by another app: \(hotKeys.failed.map { KeyboardLayoutLabel.macDisplay(for: $0.hotkey) }.joined(separator: ", "))"
            state = "hotkeys on \(listed)\(failedText)"
            if !hotKeys.lastFailed.isEmpty, !announcedHotKeyConflict {
                announcedHotKeyConflict = true
                let taken = hotKeys.lastFailed.filter { $0.kind == .takenByAnotherApp }
                let unsupported = hotKeys.lastFailed.filter { $0.kind == .unsupportedKey }
                let keys = hotKeys.lastFailed.map { KeyboardLayoutLabel.macDisplay(for: $0.binding.hotkey) }.joined(separator: ", ")
                let detail = !taken.isEmpty
                    ? loc("Another app is using these shortcut keys: %@", keys)
                    : loc("These shortcuts use a key that cannot be registered: %@", unsupported.map { KeyboardLayoutLabel.macDisplay(for: $0.binding.hotkey) }.joined(separator: ", "))
                hud.show(loc("Some shortcuts are unavailable"), detail: detail, seconds: 5)
            }
            settings?.updateExternalConflicts(externalConflictActionIDs)
        } else {
            hotKeys.unregister()
            state = "hotkeys off"
        }
        if state != loggedHotKeys {
            loggedHotKeys = state
            Log.write("\(state) (\(front))")
        }
    }

    @objc private func frontAppChanged(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        refreshHotKeys(front: app?.bundleIdentifier)
        // Re-learn each time a terminal comes to the front — so the value is ready before the menu is opened.
        refreshAutomation()
        if let app, app.bundleIdentifier == Detector.orcaBundleID { prepareOrca(pid: app.processIdentifier) }
        if let app, app.bundleIdentifier == Detector.t3CodeBundleID { prepareT3Code(pid: app.processIdentifier) }
    }

    /// Orca makes its tabs readable up to a minute after it is first asked (`OrcaView.StripReading.pageNotReady`): ask as soon as it
    /// is in front, not when a hotkey is pressed. Orca comes to the front as it starts, when it refuses, so ask again each second
    /// until it takes the request (for at most 30 seconds). Off the main thread, as an accessibility call waits for Orca to answer.
    /// Each call replaces the one before (Orca quitting comes to the front too, just before the new one starts).
    private func prepareOrca(pid: pid_t) {
        guard GhosttyScreen.trusted() else { return }
        orcaRequest += 1
        askOrca(pid: pid, request: orcaRequest, attempt: 1)
    }

    private func prepareT3Code(pid: pid_t) {
        guard GhosttyScreen.trusted() else { return }
        orcaPreparing.async {
            _ = T3CodeView.prepare(pid: pid)
        }
    }

    private func askOrca(pid: pid_t, request: Int, attempt: Int) {
        orcaPreparing.async { [weak self] in
            let taken = OrcaView.prepare(pid: pid)
            DispatchQueue.main.async {
                guard let self, request == self.orcaRequest else { return }
                if taken {
                    if self.orcaPrepared != pid {
                        self.orcaPrepared = pid
                        Log.write("Orca asked to make its tabs readable (pid \(pid), attempt \(attempt))")
                        self.checkOrca(pid: pid, after: OrcaSelfCheck.firstDelay, last: false)
                    }
                } else if attempt < 30, let orca = NSRunningApplication(processIdentifier: pid), !orca.isTerminated {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.askOrca(pid: pid, request: request, attempt: attempt + 1) }
                } else if attempt >= 30 {
                    Log.write("Orca did not take the request to make its tabs readable (pid \(pid), \(attempt) attempts)")
                }
            }
        }
    }

    /// Once per Orca process, a minute after it took the request: run the hotkey's lookup once, silently (no keys, nothing sent),
    /// and log whether a hotkey would work, with counts only (`OrcaSelfCheck.line`). An Orca update that this reader cannot follow shows up
    /// in the log at the first Orca start after it, on every Mac, before a hotkey is refused. If not readable, one more read two
    /// minutes later — never more than two reads per Orca process. The first is scheduled only when `orcaPrepared` changes.
    /// With the display asleep or the screen locked it does not read (Orca hides its page then): it looks again every 30 seconds and
    /// reads once the screen has been usable for 30 seconds with no sleep or lock in between (`screenUsableSince`).
    private func checkOrca(pid: pid_t, after delay: TimeInterval, last: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.orcaPrepared == pid, let orca = NSRunningApplication(processIdentifier: pid), !orca.isTerminated,
                  GhosttyScreen.trusted() else { return }
            let usableFor = self.screenUsableSince.map { Date().timeIntervalSince($0) }
            guard OrcaSelfCheck.screenAllows(awakeNow: ScreenState.awake(), usableFor: usableFor) else {
                self.checkOrca(pid: pid, after: OrcaSelfCheck.screenPoll, last: last)
                return
            }
            self.detector.async {
                // The hotkey's own lookup for this Orca process, without sending anything: a strip that is found but cannot be
                // resolved (an active mark Orca renamed, say) counts as not readable, as a hotkey would be refused.
                // Orca's terminal and session lists come from its runtime: only check the process that runtime belongs to.
                let result: OrcaSelfCheck.Result
                if let skip = OrcaSelfCheck.Result.runtime(OrcaRuntime.runtimePID(), checking: pid) {
                    result = skip
                } else {
                    do {
                        switch try Detector.orcaActive(pid: pid, loadTerminals: Detector.orcaTerminals) {
                        case .terminal: result = .found
                        case .chat: result = .foundChat
                        }
                    } catch {
                        result = OrcaSelfCheck.Result(error: error)
                    }
                }
                Log.write(OrcaSelfCheck.line(orcaVersion: OrcaView.runningVersion(pid: pid), pid: pid, result: result))
                if result.worthRetrying, !last {
                    DispatchQueue.main.async { self.checkOrca(pid: pid, after: OrcaSelfCheck.secondDelay, last: true) }
                }
            }
        }
    }

    private func watchScreen() {
        screenUsableSince = ScreenState.awake() ? Date() : nil
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            workspace.addObserver(self, selector: #selector(screenStopped), name: name, object: nil)
        }
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(screenMayBeUsable), name: name, object: nil)
        }
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenStopped), name: .init("com.apple.screenIsLocked"), object: nil)
        distributed.addObserver(self, selector: #selector(screenMayBeUsable), name: .init("com.apple.screenIsUnlocked"), object: nil)
    }

    @objc private func screenStopped() { screenUsableSince = nil }

    /// A wake or an unlock: usable from now if the display is awake and the session unlocked (a wake can still show the lock screen).
    @objc private func screenMayBeUsable() {
        screenUsableSince = ScreenState.awake() ? Date() : nil
    }

    /// Reads the Automation permission again off the main thread and puts it in `automation`. If the previous check has not finished, does not put in a new one.
    private func refreshAutomation() {
        guard !checkingAutomation else { return }
        let terminals = Permissions.installedAutomatedTerminals.map(\.bundleID)
        guard !terminals.isEmpty else { return }
        checkingAutomation = true
        permissionQueue.async { [weak self] in
            var found: [String: Permissions.Automation] = [:]
            for bundleID in terminals { found[bundleID] = Permissions.automation(bundleID: bundleID) }
            DispatchQueue.main.async {
                self?.automation = found
                self?.checkingAutomation = false
            }
        }
    }

    // MARK: - Switching

    private enum Action {
        case preset(Int)
        case effort(up: Bool)

        var label: String {
            switch self {
            case .preset(let slot): return "preset \(slot)"
            case .effort(let up): return up ? "effort up" : "effort down"
            }
        }
    }

    /// Checks whether Ghostty and iTerm2 may be driven. If the user has not been asked yet, asks here and waits for the answer (called from the worker thread).
    /// While the permission dialog is showing, that dialog is frontmost — if after permission is granted the terminal does not come back to the front (the user went to another app meanwhile), nothing is sent.
    private func confirmAutomation(bundleID: String, appName: String, action: Action) throws {
        let asked = try AutomationConsent.ensure(bundleID: bundleID, appName: appName, willAsk: {
            DispatchQueue.main.async {
                self.cancelProgress()
                self.hud.show(loc("Allow Slash Command to control %@", appName),
                              detail: loc("macOS is asking for permission. Click Allow and the switch continues."), seconds: nil)
            }
        }, note: { Log.write("\(action.label): \($0)") })
        guard asked else { return }
        Log.write("\(action.label): automation \(appName): allowed")
        DispatchQueue.main.async {
            guard self.busy, !self.awaitingConfirmation else { return }
            self.progressShown = true
            self.showNotice(Notice.progress(target: self.progressTarget))
        }
        try AutomationConsent.requireFront(bundleID: bundleID, appName: appName)
    }

    private func showNotice(_ notice: Notice) {
        hud.show(notice.title, detail: notice.detail, seconds: notice.seconds)
    }

    private func cancelProgress() {
        progressWork?.cancel()
        progressWork = nil
        progressShown = false
        progressTarget = nil
    }

    private func perform(_ action: Action) {
        switch PressGate.decide(busy: busy, awaitingConfirmation: awaitingConfirmation) {
        case .dropSilently:
            return
        case .dropWithNotice:
            hud.show(loc("Still switching"), detail: loc("Press again when it is done."))
            return
        case .run:
            break
        }
        guard let front = NSWorkspace.shared.frontmostApplication, let bundleID = front.bundleIdentifier else { return }
        let appName = front.localizedName ?? bundleID
        // Carry the pid that is frontmost now, so that with two instances of the same terminal app the keys go to "the process where the key was pressed".
        let frontPID = front.processIdentifier
        // Ghostty's screen is read through accessibility. Without the permission, open System Settings once per launch and stop here.
        if bundleID == Detector.ghosttyBundleID, !Permissions.accessibility {
            var error = SlashCommandError(loc("Slash Command reads the Ghostty screen to check the input box. Turn on Slash Command in the list that just opened, then press again."), reason: .needsAccessibility)
            error.needsAccessibility = true
            let opened = permissionPromptGate.shouldAutoOpen(.accessibility)
            if opened { Permissions.openAccessibility() }
            Log.write("failed \(action.label): [\(error.disposition.rawValue)/\(error.reason.rawValue)] no Accessibility permission\(opened ? " — opened System Settings" : "")")
            lastSwitch = LastSwitchRecord.failed(error)
            showNotice(Notice.make(error: error))
            return
        }
        busy = true
        progressTarget = nil
        progressShown = false
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.busy, !self.awaitingConfirmation else { return }
            self.progressShown = true
            self.showNotice(Notice.progress(target: self.progressTarget))
        }
        progressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)

        worker.async { [store] in
            let trace = Trace()
            var switcher: Switcher?
            var resolvedTarget: Target?
            let outcome = Result { () throws -> SwitchResult in
                var made = Switcher(config: try store.load())
                made.trace = trace
                made.onGateViolation = { Log.write($0.logLine) }
                // If claude asks again whether to change the model, tell the user, wait until they choose, then finish up.
                made.onAwaitingUser = { model in
                    Log.write("awaiting confirmation \(action.label)")
                    DispatchQueue.main.async {
                        self.cancelProgress()
                        self.awaitingConfirmation = true
                        self.hud.show(loc("Press Enter to confirm"),
                                      detail: loc("Claude Code is asking whether to switch to %@ (it re-reads the conversation).", model), seconds: nil)
                    }
                }
                switcher = made
                try self.confirmAutomation(bundleID: bundleID, appName: appName, action: action)
                trace.mark("automation")
                let target = try Detector.target(bundleID: bundleID, appName: appName, frontPID: frontPID)
                resolvedTarget = target
                DispatchQueue.main.async {
                    self.progressTarget = target
                    if self.progressShown, self.busy, !self.awaitingConfirmation {
                        self.showNotice(Notice.progress(target: target))
                    }
                }
                trace.mark("find target")
                switch action {
                case .preset(let slot): return try made.apply(slot: slot, to: target, deferFinalCheck: true)
                case .effort(let up): return try made.stepEffort(up: up, on: target)
                }
            }
            let successNotice = switcher?.config.successNotice ?? false
            // Show the notification first — the re-check of the defaults (0.25 s) comes after.
            DispatchQueue.main.async {
                self.cancelProgress()
                self.awaitingConfirmation = false
                switch outcome {
                case .success(let result):
                    self.lastSwitch = LastSwitchRecord.switched(result)
                    Log.write("applied \(action.label): \(result.logSummary)\(result.confirmed ? "" : " (no confirmation text)") → \(result.target.agent.rawValue)@\(result.target.host.appName)\(result.warning.map { " ⚠️ " + $0 } ?? "")")
                    if let notice = Notice.make(result: result, successNotice: successNotice) {
                        self.showNotice(notice)
                    } else {
                        // The notice for a switch that worked is off: take down "Press Enter to confirm" or progress HUD if still up, and tell VoiceOver only.
                        self.hud.hide()
                        self.hud.announce(result.summary)
                    }
                case .failure(let error as SlashCommandError) where error.awaitingUser:
                    self.lastSwitch = LastSwitchRecord.failed(error)
                    Log.write("awaiting confirmation \(action.label): [\(error.disposition.rawValue)/\(error.reason.rawValue)] \(SlashCommandError.logText(error))")
                    self.showNotice(Notice.make(error: error, target: resolvedTarget))
                case .failure(let error as SlashCommandError) where error.nothingToDo:
                    // There was nothing to change (already at the highest level, etc.) — this is a notice, not a failure.
                    self.lastSwitch = LastSwitchRecord.failed(error)
                    Log.write("unchanged \(action.label): [\(error.disposition.rawValue)/\(error.reason.rawValue)] \(SlashCommandError.logText(error))")
                    self.showNotice(Notice.make(error: error, target: resolvedTarget))
                case .failure(let error as SlashCommandError) where error.needsAccessibility:
                    self.lastSwitch = LastSwitchRecord.failed(error)
                    let opened = self.permissionPromptGate.shouldAutoOpen(.accessibility)
                    if opened { Permissions.openAccessibility() }
                    Log.write("failed \(action.label): [\(error.disposition.rawValue)/\(error.reason.rawValue)] \(SlashCommandError.logText(error))\(opened ? " — opened System Settings" : "")")
                    self.showNotice(Notice.make(error: error, target: resolvedTarget))
                case .failure(let error as SlashCommandError) where error.needsAutomation:
                    self.lastSwitch = LastSwitchRecord.failed(error)
                    let opened = self.permissionPromptGate.shouldAutoOpen(.automation)
                    if opened { Permissions.openAutomation() }
                    Log.write("failed \(action.label): [\(error.disposition.rawValue)/\(error.reason.rawValue)] \(SlashCommandError.logText(error))\(opened ? " — opened System Settings" : "")")
                    self.showNotice(Notice.make(error: error, target: resolvedTarget))
                case .failure(let error):
                    self.lastSwitch = LastSwitchRecord.failed(error)
                    if let sc = error as? SlashCommandError {
                        Log.write("failed \(action.label): [\(sc.disposition.rawValue)/\(sc.reason.rawValue)] \(SlashCommandError.logText(sc))")
                        if let diagnostic = sc.diagnostic { Log.write("orca read: \(diagnostic)") }
                    } else {
                        Log.write("failed \(action.label): \(SlashCommandError.logText(error))")
                    }
                    self.showNotice(Notice.make(error: error, target: resolvedTarget))
                }
            }
            if case .success(let result) = outcome, let before = result.pendingRestore, let switcher,
               let late = switcher.verifyRestore(before) {
                Log.write("⚠️ \(late)")
                if let notice = Notice.make(result: result.withWarning(late), successNotice: true) {
                    DispatchQueue.main.async { self.showNotice(notice) }
                }
            }
            Log.write("timing \(action.label): \(trace.report)")
            DispatchQueue.main.async {
                self.cancelProgress()
                self.awaitingConfirmation = false
                self.busy = false
                if let pending = self.pendingUpdateStatus {
                    self.pendingUpdateStatus = nil
                    self.scheduleUpdateAlert(pending)
                }
            }
        }
    }

    // MARK: - Menu

    /// Increases by one each time the menu opens. Keeps a late "front session" answer from altering a menu that was opened again in the meantime.
    private var menuOpening = 0
    private var headerItem: NSMenuItem?
    private var presetItems: [(item: NSMenuItem, slot: Slot, number: Int)] = []
    private var emptyPresetsItem: NSMenuItem?
    private var missingAgentItem: NSMenuItem?
    private var effortItems: [(item: NSMenuItem, action: Selector)] = []
    private var menuFrontBundleID: String?

    /// The "front session" the menu knows.
    private enum Front {
        /// A supported terminal is not frontmost.
        case unsupported
        /// Not known yet — it is being worked out (the menu is fixed when the answer arrives), or it cannot be known without asking.
        case checking(appName: String)
        case agent(Target)
        /// No agent was found in that terminal.
        case none(appName: String)
    }

    /// The main thread briefly waits for and receives an answer worked out by another thread.
    private final class Answer {
        private let lock = NSLock()
        private let ready = DispatchSemaphore(value: 0)
        private var value: Target??
        /// The main thread gave up waiting — if the answer arrives, the menu must be fixed. Read and written only on the main thread.
        var late = false

        func give(_ target: Target?) {
            lock.lock()
            value = .some(target)
            lock.unlock()
            ready.signal()
        }

        func wait(seconds: Double) -> Target?? {
            _ = ready.wait(timeout: .now() + seconds)
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // The menu is drawn from the "already known" permission state. Read it again in the background for the next time it is opened.
        refreshAutomation()
        let app = NSWorkspace.shared.frontmostApplication
        let bundleID = app?.bundleIdentifier ?? ""
        fill(menu, bundleID: bundleID, appName: app?.localizedName ?? bundleID, frontPID: app?.processIdentifier)
    }

    private func fill(_ menu: NSMenu, bundleID: String, appName: String, frontPID: Int32? = nil) {
        menuOpening += 1
        menuFrontBundleID = bundleID
        build(menu, front: frontSession(bundleID: bundleID, appName: appName, frontPID: frontPID, menu: menu))
    }

    /// The front session's agent — lets the menu show "what pressing it now will do". Sends nothing.
    private func frontSession(bundleID: String, appName: String, frontPID: Int32? = nil, menu: NSMenu) -> Front {
        guard Detector.supportedBundleIDs.contains(bundleID) else { return .unsupported }
        // During a switch, do not touch that terminal.
        guard !busy else { return .checking(appName: appName) }
        if Permissions.automatedTerminals.contains(where: { $0.bundleID == bundleID }) {
            // Ghostty and iTerm2 are read with AppleScript, and AppleScript runs on the main thread — read right here (usually tens of ms; the script has a time limit).
            // Read only when we "know" that Automation is allowed: merely opening the menu must not bring up a permission dialog,
            // and the permission check itself is not done here (the main thread) either — look at the value learned beforehand.
            // If it is not allowed or not yet known, that is "unknown", not "not found" — only the app name is written in the header.
            guard automation[bundleID] == .allowed else { return .checking(appName: appName) }
            return (try? Detector.target(bundleID: bundleID, appName: appName, frontPID: frontPID)).map(Front.agent) ?? .none(appName: appName)
        }
        // Orca is read off the main thread (about 0.1 s). If it arrives within 0.25 s it is drawn as is; if late, the menu is fixed after it arrives.
        let answer = Answer()
        let opening = menuOpening
        detector.async { [weak self] in
            let target = try? Detector.target(bundleID: bundleID, appName: appName, frontPID: frontPID)
            answer.give(target)
            DispatchQueue.main.async {
                guard let self, answer.late, opening == self.menuOpening else { return }
                self.show(target.map(Front.agent) ?? .none(appName: appName))
            }
        }
        if let arrived = answer.wait(seconds: 0.25) {
            return arrived.map(Front.agent) ?? .none(appName: appName)
        }
        answer.late = true
        return .checking(appName: appName)
    }

    private func modifierMask(_ modifiers: [String]) -> NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(modifiers.compactMap {
            ["shift": .shift, "option": .option, "control": .control, "command": .command][$0]
        })
    }

    private func applyHotkey(_ hotkey: Hotkey, to item: NSMenuItem) {
        if let resolved = hotkey.resolvedKey {
            item.keyEquivalent = KeyboardLayoutLabel.menuKeyEquivalent(for: resolved)
        } else {
            item.keyEquivalent = hotkey.key
        }
        item.keyEquivalentModifierMask = modifierMask(hotkey.modifiers)
    }

    private func build(_ menu: NSMenu, front: Front) {
        menu.removeAllItems()
        presetItems = []
        emptyPresetsItem = nil
        missingAgentItem = nil
        effortItems = []
        let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        header.isEnabled = false
        headerItem = header
        menu.addItem(header)
        if let lastSwitch {
            let recent = NSMenuItem(title: lastSwitch.menuLine(), action: nil, keyEquivalent: "")
            recent.isEnabled = false
            menu.addItem(recent)
        }
        menu.addItem(.separator())

        var supported = true
        if case .unsupported = front { supported = false }
        if case .none = front { supported = false }
        var modifierWarning: String?
        var shortcutWarning: String?
        var duplicateShortcutWarning: String?
        var unknownKeyCount = 0
        do {
            let config = try store.load()
            modifierWarning = config.modifierWarning
            shortcutWarning = config.shortcutWarning
            duplicateShortcutWarning = config.duplicateShortcutWarning(keyLabel: KeyboardLayoutLabel.display(for:))
            unknownKeyCount = config.unknownKeys.count
            for (index, slot) in config.slots.enumerated() {
                let item = NSMenuItem(title: "", action: #selector(menuApply(_:)), keyEquivalent: "")
                applyHotkey(config.effectiveShortcut(forSlot: index), to: item)
                item.tag = index + 1
                item.target = self
                menu.addItem(item)
                presetItems.append((item, slot, index + 1))
            }
            if config.slots.isEmpty {
                let empty = item(loc("No presets yet — add one in Settings"), #selector(openSettings))
                menu.addItem(empty)
                emptyPresetsItem = empty
            }
            let addAgent = item("", #selector(openSettings))
            addAgent.isHidden = true
            menu.addItem(addAgent)
            missingAgentItem = addAgent
            if config.effortKeys {
                menu.addItem(.separator())
                for (title, action, hotkey) in [(loc("Raise Effort"), #selector(menuEffortUp), config.effectiveEffortUpShortcut),
                                                (loc("Lower Effort"), #selector(menuEffortDown), config.effectiveEffortDownShortcut)] {
                    let entry = item(title, supported ? action : nil)
                    applyHotkey(hotkey, to: entry)
                    menu.addItem(entry)
                    effortItems.append((entry, action))
                }
            }
        } catch {
            menu.addItem(warning(loc("The presets file could not be read — open Settings…"), #selector(openSettings)))
        }
        show(front)

        // Shown only when there is something to fix. If everything is fine, the menu says nothing about permissions (the state is in the settings window).
        var problems: [NSMenuItem] = []
        if let modifierWarning {
            problems.append(warning(modifierWarning, #selector(openSettings)))
        }
        if let shortcutWarning {
            problems.append(warning(shortcutWarning, #selector(openSettings)))
        }
        if let duplicateShortcutWarning {
            problems.append(warning(duplicateShortcutWarning, #selector(openSettings)))
        }
        if unknownKeyCount > 0 {
            let text = unknownKeyCount == 1
                ? loc("1 unused key in presets file — open Settings…")
                : loc("%@ unused keys in presets file — open Settings…", String(unknownKeyCount))
            problems.append(warning(text, #selector(openSettings)))
        }
        let takenFailed = hotKeys.lastFailed.filter { $0.kind == .takenByAnotherApp }
        if !takenFailed.isEmpty {
            let keys = takenFailed.map { KeyboardLayoutLabel.macDisplay(for: $0.binding.hotkey) }.joined(separator: ", ")
            problems.append(warning(loc("Another app is using these shortcut keys: %@", keys), #selector(openSettings)))
        }
        let unsupportedFailed = hotKeys.lastFailed.filter { $0.kind == .unsupportedKey }
        if !unsupportedFailed.isEmpty {
            let keys = unsupportedFailed.map { KeyboardLayoutLabel.macDisplay(for: $0.binding.hotkey) }.joined(separator: ", ")
            problems.append(warning(loc("These shortcuts use a key that cannot be registered: %@", keys), #selector(openSettings)))
        }
        if Permissions.needsAccessibilityWarning(frontBundleID: menuFrontBundleID) {
            problems.append(warning(loc("Turn On %@…", SettingsNames.accessibility), #selector(openAccessibilitySettings)))
        }
        let denied = Permissions.automatedTerminals.filter { automation[$0.bundleID] == .denied }.map(\.name)
        if !denied.isEmpty {
            problems.append(warning(loc("Allow Automation for %@…", denied.joined(separator: " · ")), #selector(openAutomationSettings)))
        }
        if !problems.isEmpty {
            menu.addItem(.separator())
            problems.forEach(menu.addItem)
        }

        menu.addItem(.separator())
        menu.addItem(item(loc("Settings…"), #selector(openSettings), key: ","))
        menu.addItem(item(loc("Show Log"), #selector(showLog)))
        menu.addItem(item(loc("Check for Updates…"), #selector(checkForUpdates)))
        menu.addItem(item(loc("Report a Problem…"), #selector(reportProblem)))
        menu.addItem(.separator())
        menu.addItem(item(loc("Quit Slash Command"), #selector(quit), key: "q"))
    }

    /// Writes the header and the preset-line text to match the front session. Also called while the menu is showing (a late answer).
    private func show(_ front: Front) {
        var agent: Agent?
        var usable = true
        switch front {
        case .unsupported:
            headerItem?.title = loc("Works in Ghostty, Orca, T3 Code, iTerm2, WezTerm and kitty")
            usable = false
        case .checking(let appName):
            headerItem?.title = appName
        case .agent(let target):
            if case .t3CodeChat = target.host {
                // T3 Code's passive agent is only inferred from the model name until the picker opens; keep every preset clickable.
                agent = nil
                headerItem?.title = target.host.appName
            } else {
                agent = target.agent
                headerItem?.title = "\(target.agent.displayName) · \(target.host.appName)"
            }
        case .none(let appName):
            headerItem?.title = loc("%@ — no agent found in the front session", appName)
            usable = false
        }
        var matchedAny = false
        for entry in presetItems {
            if let title = entry.slot.compactMenuTitle(for: agent) {
                entry.item.title = title
                entry.item.action = usable ? #selector(menuApply(_:)) : nil
                matchedAny = true
            } else if let agent {
                // This number has no setting for that agent — pressing it now does nothing.
                let name = entry.slot.name.isEmpty ? loc("Preset %@", entry.number) : entry.slot.name
                entry.item.title = loc("%@ — not set for %@", name, agent.displayName)
                entry.item.action = nil
            }
        }
        if let missingAgentItem {
            if let agent, !matchedAny {
                missingAgentItem.title = loc("Add %@ in Settings…", agent.displayName)
                missingAgentItem.isHidden = false
                emptyPresetsItem?.isHidden = true
            } else {
                missingAgentItem.isHidden = true
                emptyPresetsItem?.isHidden = false
            }
        }
        for entry in effortItems {
            entry.item.action = usable ? entry.action : nil
        }
    }

    /// For development: builds the menu and returns it as text, one line per item. Waits briefly so that Orca's late answer is also received.
    /// If `bundleID` is given, that app is treated as frontmost (to check without changing the frontmost app).
    func menuText(asIfFront bundleID: String? = nil) -> String {
        // Called without launching the app, so the Automation permission is not yet known. Have it worked out off the main thread and wait only briefly here
        // (if it does not finish, draw with it unknown — the same rule as the menu).
        refreshAutomation()
        let deadline = Date().addingTimeInterval(2)
        while checkingAutomation, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        let menu = NSMenu()
        if let bundleID {
            let name = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.localizedName ?? bundleID
            fill(menu, bundleID: bundleID, appName: name)
        } else {
            menuNeedsUpdate(menu)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        return menu.items.filter { !$0.isHidden }.map { item in
            if item.isSeparatorItem { return "  ────" }
            let state = item.action == nil || !item.isEnabled ? "·" : "▸"
            let mask = item.keyEquivalentModifierMask
            let symbols = [(NSEvent.ModifierFlags.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")].filter { mask.contains($0.0) }.map(\.1).joined()
            let key = item.keyEquivalent.isEmpty ? "" : "   [\(symbols)\(item.keyEquivalent)]"
            return "\(state) \(item.title)\(key)"
        }.joined(separator: "\n")
    }

    private func item(_ title: String, _ action: Selector?, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func warning(_ title: String, _ action: Selector?) -> NSMenuItem {
        let entry = item(title, action)
        entry.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: loc("Warning"))
        return entry
    }

    private var externalConflictActionIDs: Set<Int> {
        Set(hotKeys.lastFailed.filter { $0.kind == .takenByAnotherApp }.map(\.binding.id))
    }

    @objc private func menuApply(_ sender: NSMenuItem) {
        perform(.preset(sender.tag))
    }

    @objc private func menuEffortUp() { perform(.effort(up: true)) }
    @objc private func menuEffortDown() { perform(.effort(up: false)) }
    @objc private func showLog() { Log.reveal() }

    @objc private func openSettings() {
        if settings == nil {
            settings = SettingsWindowController(store: store,
                                                onSaved: { [weak self] in self?.refreshHotKeys() },
                                                onRecordingChanged: { [weak self] recording in self?.setHotKeysSuspended(recording) })
        }
        settings?.updateExternalConflicts(externalConflictActionIDs)
        settings?.present()
    }

    @objc private func checkForUpdates() {
        guard !checkingUpdates else { return }
        checkingUpdates = true
        UpdateCheck.fetchLatest { [weak self] status in
            DispatchQueue.main.async {
                guard let self else { return }
                self.checkingUpdates = false
                if self.busy {
                    self.pendingUpdateStatus = status
                } else {
                    self.scheduleUpdateAlert(status)
                }
            }
        }
    }

    /// Presents the update alert on the main RunLoop outside the serial main DispatchQueue so `runModal()`
    /// never blocks `DispatchQueue.main.sync` calls from background workers.
    private func scheduleUpdateAlert(_ status: UpdateCheck.Status) {
        RunLoop.main.perform { [weak self] in
            guard let self else { return }
            if self.busy {
                self.pendingUpdateStatus = status
                return
            }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            switch status {
            case .updateAvailable(let current, let latest):
                alert.messageText = loc("Slash Command %@ is available.", latest.version)
                alert.informativeText = loc("You are currently using %@. Open the release page to download it, or run brew upgrade --cask slash-command.", current)
                alert.addButton(withTitle: loc("Open Release Page"))
                alert.addButton(withTitle: loc("Later"))
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(latest.url)
                }
            case .upToDate(let current):
                alert.messageText = loc("Slash Command is up to date.")
                alert.informativeText = loc("Slash Command %@ is the newest version.", current)
                alert.addButton(withTitle: loc("OK"))
                alert.runModal()
            case .failed(let reason):
                alert.messageText = loc("Could not check for updates.")
                alert.informativeText = reason
                alert.addButton(withTitle: loc("OK"))
                alert.runModal()
            }
        }
    }

    @objc private func reportProblem() { ProblemReport.open() }

    @objc private func openAccessibilitySettings() { Permissions.openAccessibility() }
    @objc private func openAutomationSettings() { Permissions.openAutomation() }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
