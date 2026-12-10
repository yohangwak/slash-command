# Orca on Windows: where the visible tab comes from

## The question the app has to answer

Before a key is sent the app must know two things about Orca:

1. **Which workspace is on screen.**
2. **Which tab of that workspace has focus**, and which pane of that tab.

On a Mac both come from the window itself: the sidebar's current row and the tab strip, read through Accessibility, then matched against Orca's lists ([Terminals](terminals.md#orca)). On Windows the app has never read the window. It read one row of Orca's state database instead.

## Why the state database stopped working

| Orca | What changed | Source |
|---|---|---|
| 1.4.255 | `workspaceSession` is stored as per-entry rows (`profile_state_document_parts`). The old `profile_state_documents` row is only refreshed now and then for downgrades, so it is stale between refreshes. | stablyai/orca #39974, first released in v1.4.255 |
| 1.4.302 | The downgrade refresh is removed. The old row is never written again. | stablyai/orca #61132, first released in v1.4.302 |

A stale row names a workspace and a tab that may no longer be on screen, and a hidden terminal has an input box too. Slash Command 1.0.5 and later therefore refuses when the split table holds `workspaceSession` (`OrcaState.legacyRowIsAuthoritative`).

The Mac pages say "Orca 1.4.256" for the same change because that is the version it was first measured on (2026-11-11). The change itself shipped in 1.4.255.

## Sources that were checked

Measured on 2026-12-10 with Orca 1.4.304 on a Mac, through the runtime socket the app already uses. The runtime is the same code on Windows, where it listens on a named pipe.

| Source | What it gives | Verdict |
|---|---|---|
| Old state row (`profile_state_documents`) | Workspace and tab as last mirrored | Dead since 1.4.255. Keep refusing. |
| Split rows (`profile_state_document_parts`) | The same fields, written by Orca's writer process | Not used. It is a private on-disk layout (1,185 rows for one domain here), written after the runtime already knows the value, so it can only be later than the runtime. |
| `worktree.ps` → `isActive` | The workspace Orca's main process holds as active. Exactly one of 134 workspaces was marked. 5–21 ms, about 310 KB. | **Use as the workspace witness.** It follows the window by Orca's own save delay (see below). |
| `session.tabs.list` | For one workspace: tab groups, each group's active tab, the focused group. 2–3 ms. Already used on a Mac. | **Use as the tab witness.** |
| `terminal.list` (`visualLayouts`) | For one tab: the active pane. Already used. | Keep. |
| Window title | Orca's main window never sets a title per workspace | Rejected. |
| `ui.get` → `lastActiveWorktreeId` | `null` on a running Orca | Rejected. |
| `terminal.resolveActive`, `terminal.show` without a handle | The first terminal with an active pane, not the one on screen | Rejected (same result as the 2026-10-05 measurement). |
| UI Automation of Orca's window | The sidebar's current row and the tab strip, as on a Mac | The only source that sees the window. Not built. See "Later". |

### How late `isActive` can be

Orca's window saves its session to the main process through a debounced writer: 150 ms after the last change by default (`createSessionWriteSubscriber`, `debounceMs = 150`), later when a save is already in flight, and not at all until the window has finished loading its session. So right after you switch workspaces, `isActive` still names the one you left. How long that lasts on a real machine has not been measured.

## The protocol

Every step fails closed: a missing field, a wrong shape or a disagreement means nothing is sent.

1. **Runtime identity.** The foreground window's process must be the process named in `orca-runtime.json` (`pid`). Otherwise another Orca's lists would be read.
2. **Workspace witness.** Call `worktree.ps`. Require `truncated == false`, exactly one entry with `isActive == true`, and that entry's `hostId == "local"`. A paired or SSH host is refused as today.
3. **Tab witness.** Call `session.tabs.list` for that workspace. Require the answer's `worktree` to be that workspace and take the focused group's active tab (`OrcaView.sessionTabs`). A chat, browser or file tab is not a terminal: refuse with the existing message.
4. **Pane.** Take the tab's active pane from `terminal.list` (`OrcaState.pane`), then the agent from the process table (`ORCA_TERMINAL_HANDLE`), as today.
5. **Stability.** Read steps 2 and 3 a second time, no sooner than 300 ms after the first read. Both reads must name the same workspace and tab. A switch that Orca had not saved at the first read shows up as a difference at the second.
6. **Screen.** The agent's input box must be visible on that terminal before the first key, as for every terminal.

What this does not prove: that the workspace Orca's main process calls active is the one drawn in the window at this instant. A press inside Orca's save delay, when that delay is longer than the gap between the two reads, would still go to the workspace you just left.

## Before sending is turned on

Sending stays refused until both hold:

- **On a Mac**, where Accessibility gives the truth: with `slashcommand probe` recording the sidebar's current workspace next to `worktree.ps`' `isActive`, over at least 200 workspace switches by click and by shortcut, the two agree at the end of every switch, and the time `isActive` stays behind is under 300 ms in every one.
- **On a Windows PC with Orca 1.4.302 or later**: the six steps above pick the terminal on screen in 50 of 50 presses, including presses made right after a switch.

If the Mac measurement shows a delay over 300 ms, the second read moves out to cover it or the protocol waits for the window reader below.

## Later

- **UI Automation.** Chromium exposes the same tree to UI Automation that the Mac reader walks: DOM classes as `ClassName`, DOM ids as `AutomationId`, `aria-current` in `AriaProperties`. `OrcaView.strip` and `OrcaView.resolve` are already written against a generic node, so a Windows reader would feed them and give Windows the Mac's proof. The cost is a tree walk in `Sources/CWindowsTerminal/UIA.c` and the wait while Chromium builds the tree (12 to 46 seconds on a Mac after the first request).
- **An Orca interface.** A runtime method that answers "which workspace and tab is the window showing" from the window itself would replace every reader. None exists today.
