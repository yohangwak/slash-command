# Changelog

Notable changes to Slash Command. Versions follow [Semantic Versioning](https://semver.org).

## 1.0.9

- **Manual Check for Updates (macOS)**: added **Check for Updates…** to the menu bar menu and Settings ▸ About. Runs only when clicked (zero launch or background network requests), queries GitHub's public latest-release endpoint over an ephemeral session, validates the release URL against `github.com/yohangwak/slash-command/releases/`, and lets you open the release page when a newer version is available.
- **OpenCode 2.5.1 multi-step cursor polling fix**: wait for the visible `┃` cursor to settle on the target row after multi-step navigation in OpenCode 2.4+/2.5.1 dialogs instead of reading immediately after sending consecutive arrow keys (fixes `The OpenCode dialog was not filtered to '…'` when stepping 2+ rows in `Select variant`).
- **Antigravity 1.6.4 & OpenCode 2.5.1 verified + starter updates**:
  - Live-verified **Antigravity 1.6.4** and **OpenCode 2.5.1** in isolated tmux sessions with zero defaults-file drift and added both to `testedVersions` and [docs/agents.md](docs/agents.md).
  - Updated built-in Antigravity model suggestions and starter presets to Antigravity 1.6.4's current names (`Gemini Neon`, `Gemini Carbon`, `Gemini Helium`, `Gemini Hydrogen`) with bidirectional 1.5 ↔ 1.6.4 rename compatibility (`Gemini 4 Neon` ↔ `Gemini Neon`, etc.) across TUI, `slashcommand run`, Orca Chat UI, and T3 Code Chat UI, and updated Codex starter preset 1 to `gpt-6.3-astra`.
  - Updated README examples (`Opus 5.6`, `gpt-6.3-astra`), `docs/safety.md`, and Homebrew 7 `brew trust` notes in [docs/development.md](docs/development.md).

## 1.0.8

- **T3 Code Chat UI support (macOS)**: one-shortcut model + effort switching and Raise/Lower Effort (`⌥⌘=` / `⌥⌘-`) now work in **T3 Code** (`com.t3tools.t3code`) for Claude Code, Codex, Grok Build, Antigravity, and OpenCode chats (draft and started threads).
  - Driven entirely through macOS Accessibility (`AXManualAccessibility` + `AXPress`) with zero keystrokes and zero network connections opened by Slash Command.
  - Resolves the authoritative provider tab inside the picker (including localized pickers, **Favorites**, and virtualized lists whose active model is offscreen), expands **Show more** if needed, supports CLI slugs, OpenCode `backend/model` IDs, and Claude aliases (`opus`, `sonnet`, `fable`, `haiku`), closes the picker on exit or error, and reads the composer trigger label back to confirm.
  - Fails closed on non-chat views (Welcome, Settings, PRs, Issues, Usage), multi-model compare pickers (including cross-tab compare drafts), already-open dialogs, unsupported providers, and T3 Code's built-in terminal drawer (checked live against T3 Code 0.1.15).
- **Codex 0.180.0 & Grok 2.0.25 TUI fixes**:
  - Codex 0.180.0 shortened its `/model` autocomplete description from `choose what model and reasoning effort` to `choose model and reasoning effort`, moved the popup above the input box, and renders spaces in picker headers where `models_cache.json` `display_name` uses hyphens (`GPT-6.3 Astra` vs `GPT-6.3-Astra`); both forms are now matched cleanly.
  - Grok 2.0.25 displays workspace and runtime selectors (`<dir> ▾  Local ▾  [unified]`) on the fresh-session footer line; `GrokScreen` now recognises this footer while rejecting working/editing footers and open lists above the box.
- **iTerm2 3.7.7 Broadcast Input preflight**: check `Shell ▸ Broadcast Input` before the first write (while still rechecking before every write) so a blocked launch exits cleanly with `nothingSent` (`rc=10`) instead of `stoppedMidway` (`rc=12`) and reminds the user to open iTerm2's Shell menu once if macOS has not populated the menu checkmarks yet.
- **Claude 5.6 aliases & verified versions**:
  - Updated Claude `opus` and `sonnet` alias notes in Settings to **5.6** while keeping `claude-opus-5-5` and `claude-sonnet-5-5` selectable (#96).
  - Verified live on `Mac-Home-2` across Orca 1.4.323 (Chat UI + TUI + tmux), T3 Code 0.1.15, Ghostty 1.4.0, iTerm2 3.7.7, WezTerm, and kitty 0.49.2; added **Claude Code 2.1.358**, **Codex 0.180.0**, **Grok 2.0.25**, and **OpenCode 1.19.6** to `testedVersions`.

## 1.0.7

- **Grok 2.0.15 switching fix**: recognise Grok 2.0.15's updated bottom hint `Ctrl+.:shortcuts` alongside `Ctrl+x:shortcuts` in `GrokScreen.box` and `GrokScreen.idle` so switching works cleanly in Ghostty and other terminals instead of failing after typing `/model …`.
- **Ghostty 1.4 responsiveness & hang prevention**:
  - Pace Ghostty polling loops (`poll` and `waitForInput`) using an estimated AX cache expiry while keeping `waitUntilFresh()` conservative on the latest read, reducing AppleScript focus checks by ~60–70% without relaxing stale-screen safety.
  - Skip the redundant 520 ms fresh-screen wait in Claude Code's command flow only when the immediately preceding `waitForStamp` step already confirmed the command result on a fresh screen (~0.68 s faster when the defaults file mtime does not change).
  - Guard `GhosttyScreen` AX traversal against self-referential `AXApplication` cycles (observed when macOS returns `AXApplication` for `AXFocusedWindow` during display sleep / focus transitions) with role filtering, depth-aware visited tracking, and a fail-closed node budget.
  - Documented Ghostty's 0.5 s AX cache and the `tmux` inside Ghostty 1.4 fast path (~0.4 s) in [docs/terminals.md](docs/terminals.md).
- **Verified versions & safety fixes**:
  - Verified live on `Mac-Home-2` across Ghostty 1.4.0 (direct and tmux) and added **Claude Code 2.1.341, 2.1.345** and **Codex 0.175.0** to `testedVersions`.
  - Claude Code command confirmation now requires the input box to hold only the single command line (blocking Enter when extra draft or blank lines remain below it), and OpenCode post-choice failures report accurately instead of `Nothing was changed` when the session already moved to the new model (#93).

## 1.0.6

- **macOS menu bar UX**:
  - Added a separator between the status header and preset items for clearer visual hierarchy.
  - Inactive presets (when a non-terminal app is in front) now show a compact summary (`opus · gpt-6.2-astra +3` or the preset name) and unused-key warnings collapse to a short count (`3 unused keys in presets file — open Settings…`) so the menu stays compact instead of stretching wide.
  - When the frontmost agent has no entry in any preset, the menu now offers a clickable **Add \<Agent\> in Settings…** action right below the presets.
- **macOS Settings UX**:
  - When all required permissions are already granted, the **Permissions** section collapses to a single green summary row with a **Details** toggle, keeping presets and shortcuts visible without scrolling.
  - Modifier key toggles (`⌃` `⌥` `⇧` `⌘`) now highlight active selections with the accent color for clear contrast in both Light and Dark modes.
  - Moved the preset reorder buttons (`↑` / `↓`) next to **Delete Preset** so they are visually grouped with preset actions rather than **Add Agent**, added hover emphasis to shortcut badges, clarified the refresh button label as **Refresh Antigravity Models**, displayed unused-key details directly in Settings, and added a confirmation sheet when closing Settings with unsaved changes.
- **Verified versions & reliability**:
  - Verified live on `Mac-Home-2` across Orca 1.4.304 (terminal + Chat UI), Ghostty 1.4.0 (direct + tmux), iTerm2 3.7.7, WezTerm 0.1.0, and kitty 0.49.2; added **Claude Code 2.1.340** and **Grok 2.0.15** to `testedVersions`.
  - WezTerm frontmost lookup errors now include a non-empty fallback detail (`cli list / list-clients`) when `wezterm cli` succeeds without a matching focused pane.
- **Windows Orca target safety**: refuse to send keys when Orca's state database has split `workspaceSession` into `profile_state_document_parts_meta` (Orca 1.4.255 and later, where the legacy `profile_state_documents` row is stale) or when that authority check cannot be read, reporting a clear message instead of targeting a hidden tab or misreporting a non-terminal tab. Earlier versions (1.4.254 and earlier) continue to use the legacy row.
- **Diagnostics**: `slashcommand probe-orca` also records the sidebar's current workspace and the workspace Orca's runtime reports as active, to measure how far the runtime lags the window.

## 1.0.5

- **Orca 1.4.297+ pill tabs (macOS)**: tab strip detection now recognises Orca's pill-styled tabs (`h-pill` + `bg-pill-active-bg` / `bg-pill-bg`, fixing `could not tell which Orca tab is on screen` on Orca 1.4.297–1.4.302) while excluding sidebar rail buttons that reuse `bg-pill-*` without `h-pill`.
- **Orca Chat UI for all five agents (macOS)**: Chat UI model and effort switching now supports **Grok**, **Antigravity**, and **OpenCode** (`opencode` / `opencode2`) alongside Claude Code and Codex.
- **Orca Chat effort stepping on default options**: Raise/Lower Effort (`⌥⌘=` / `⌥⌘-`) now works on Orca chats whose current model or effort is Orca's reported default (`defaulted` / `"default"`), while post-write verification still requires Orca to confirm the new effort as `"saved"`.
- **Stronger target & write safety**: foreground-job targeting bound to terminal TTY with pre-write rechecks (including Orca terminals), Claude Enter confirmation after command echo, `GuardedIO` audit gate, and structured error reasons/dispositions across drivers.

## 1.0.4

- Default macOS shortcuts changed from `⇧⌥1`–`⇧⌥9` (`⇧⌥=` / `⇧⌥-`) to **`⌥⌘1`–`⌥⌘9`** (**`⌥⌘=`** / **`⌥⌘-`**) (`["option", "command"]`). Windows keeps `Alt+Shift` (`["option", "shift"]`) as its default so fresh Windows installs stay free of `Command`-unavailable warnings. Existing `presets.json` files keep their saved `modifiers` until you change them.
- Per-preset and effort shortcut customization: click any shortcut badge in macOS **Settings…** to record a custom key combination (letters, digits, symbols or `F1`–`F12` with at least one of Control, Option or Command; press `Esc` to cancel or `Delete` / the reset button to restore the default). Global hotkeys are temporarily suspended while recording so pressing an existing hotkey captures cleanly, and duplicate shortcuts are highlighted and blocked on save.
- `presets.json` now supports optional `shortcut` on each slot plus top-level `effortUpShortcut` and `effortDownShortcut` objects (`{ "key": …, "modifiers": […] }`) on both macOS and Windows, with invalid/duplicate shortcut warnings in the menu bar, Windows tray and `slashcommand list`.

## 1.0.3

- Grok Build (`keepDefaults` on): `GrokDefaults` now parses `~/.grok/config.toml` statement by statement (preserving CRLF, inline header comments, multi-line strings/arrays, and UTF-8 BOM) to restore only the `[models]` keys, and checks readability before sending any switch keys so unsupported TOML layouts are left untouched.
- Orca terminal safety: the hotkey path passes the frontmost Orca PID into the tab-strip reader so keys are never sent when `orca-runtime.json` belongs to another Orca process, and `OrcaRuntime.call` enforces a single overall deadline across keepalives.
- Reliability & UX fixes: `ClaudeScreen.promptText` reads from the bottom input box, `stepEffort` treats a cancelled "Change effort level?" prompt as unchanged, `AgentVersions` handles CRLF whitespace, `ModelLists` trims newlines in failure reasons, `probe-orca` preserves fractional `--seconds` values, and documentation clarifies Claude picker/command `keepDefaults` behavior and bundled CLI flags.

## 1.0.2

- Cursor CLI removed as a separate agent now that Cursor CLI has merged into Grok Build. `cursor-agent` and `agent` commands installed by Grok Build (`~/.grok/…`) continue to be recognised and switched as Grok; any existing `"cursor"` entries in `presets.json` are preserved untouched as unknown keys so existing configs keep loading cleanly. **Refresh Model Lists** now runs only `agy models` for Antigravity.
- Starter presets on a fresh install now include Antigravity (`Gemini 4 Neon` high, `Gemini 4 Carbon` high, `Gemini 4 Neon` xhigh) and Grok (`grok-4.7` high, medium, xhigh) alongside Claude Code and Codex, so newly installed Antigravity and Grok sessions work immediately without opening Settings or refreshing model lists.
- On macOS, `slashcommand doctor` now reads the running version of Grok Build 2.0 from its `agent-host-<version>-…` binary path instead of reporting `running unknown`.

## 1.0.1

Checked end to end on 2026-12-05 in isolated sessions across all six agents: Claude Code, Codex, Grok, Cursor Agent, Antigravity and OpenCode.

- Codex 0.174.0: switching works again. Codex 0.174.0 draws horizontal rules above and below its input box, which previously made the app treat the input box as not visible.
- Antigravity 1.5.24: the Effort slider now expands tab characters (`\t`) to visual columns and refuses misaligned duplicate labels, fixing an off-by-one effort selection in 80-column tmux panes where leading spaces on the label row are compressed into tabs. The picker also stops reading model rows before Orchestrator's `▸ Planner` / `Executor` sub-controls, recognises wrapped status blocks in narrow windows, keeps multi-word slider labels together (`Extra High`), and preserves non-effort parentheses in result summaries (`Orchestrator (Neon)`).
- Cursor Agent: switching now works outside git repositories (where the bottom path line has no ` · branch` suffix). Confirmation checks the exact normalized model name instead of a prefix, so `Claude Opus 5.5` no longer satisfies a switch to `Claude Opus 5`, and `Thinking` / `No Thinking` suffixes are stripped when parsing the status line.
- Grok 2.0: after moving the cursor in the speed picker, the app polls until the cursor visually moves before confirming with Enter, and presets with an empty effort no longer send a trailing space.
- Claude Code: stepping effort past the top or bottom on non-wrapping pickers (2.1.296+) now reports "Already at the highest/lowest level" cleanly.
- Orca Chat: effort matching accepts `xhigh` / `Extra High` / `extra-high` aliases after exact checks, and ambiguous model matches now report a distinct message instead of "does not offer the model".
- Codex: model slugs and efforts match case-insensitively.
- Settings: **Refresh Model Lists** now runs agent commands concurrently, skips listing headers when reporting failures, avoids writing an empty `model-lists.json`, and updates built-in Antigravity/Cursor defaults (`Gemini 4 Neon` first). Saved models that are no longer in the current model list are marked with an orange warning badge (`⚠️`), expanded Claude Code alias rows show a muted note explaining that aliases track the newest version, presets can be reordered with Up/Down buttons, control characters and backslashes are rejected on save, and `AgentCatalog` reloads cleanly when opening or refreshing Settings.
- macOS menu bar & CLI: clickable empty-preset and hotkey-conflict menu items, preset actions disabled when no terminal is in front, permissions polling limited to installed terminals, `-h` exiting 0, Windows-accurate CLI usage output, and `modifierWarning` / `--orca` accessibility status in `list` and `doctor`.
- Windows tray app: safer UTF-16 tooltip clamping, null-trimmed startup registry checks, Notepad/folder fallback when opening `presets.json`, and removal of a force-unwrap in hotkey scan-code lookup.
- Checked versions: Claude Code 2.1.337, Codex 0.174.0, Grok 2.0.9, Cursor Agent 2026.12.02-8b70b6c, Antigravity 1.5.24, OpenCode 2.4.4.

## 1.0.0

Checked end to end on 2026-12-03 with the agents and terminals current that day: Claude Code, Codex, Grok, Antigravity and OpenCode in Orca's terminals, Ghostty, iTerm2, WezTerm, kitty and tmux, and Claude and Codex in Orca's Chat UI.

- Grok Build 2.0: switching works again. Grok 2.0 asks for the speed (Standard or Fast) after the model; the app keeps the speed the session had and stops if the picker does not show it. Effort levels come from Grok 2.0's model list (`~/.grok/agent-host/models_cache.json`). A `cursor-agent` command made by the Grok 2.0 installer is treated as Grok.
- Grok in Orca: Orca hands over Grok's input row without its text, so typed text looked like an empty box. The app now puts Orca's copy of the text back and sends nothing while you have text there.
- Antigravity 1.5: switching works again. The app reads the `READY` state on the input box's top border and treats the "… mode: … (shift+tab to cycle)" notice as an empty box. An agent started from the Homebrew `antigravity-cli` cask is recognised.
- OpenCode 2.4: switching works again with the new model and variant dialogs. The app moves by the dialog's visible cursor and checks it is on the wanted row before pressing Enter.
- Ghostty 1.4: the app finds the agent from the terminal's tty, so an agent started without a title or folder is found, and tmux inside Ghostty is followed into its pane. Ghostty 1.3 works as before.
- OpenCode: dialog columns are counted in screen cells, so Korean, Chinese or Japanese text in the conversation to the left of the model dialog no longer shifts what the app reads. In OpenCode 2.4's dialogs Enter is pressed only after seeing the cursor on the wanted row, and nothing is typed into a dialog the app cannot read.
- Grok 2.0: the speed picker is read only from the two rows directly above the input box, the switch counts only once the session shows its old speed again, and Esc is sent only while the picker is on screen.
- OpenCode: a switch that OpenCode undid no longer counts as done. OpenCode 2.4 applies its `model.json` to running sessions, so putting the variant back turned the session back to its old variant while the app reported success. With OpenCode 2.4 the app now puts back only the model new sessions start on (`recent`); the variant it chose stays saved for that model, as when you choose it in OpenCode. Earlier versions are unchanged. The model line is checked again after putting the default back.
- Antigravity 1.5: in a window wide enough for its status block to fit on one line (about 150 columns), the input box was not recognised and nothing was switched. That one-line status is read now.
- Antigravity 1.5: only the mode notices Antigravity shows (Auto, Plan, Accept-edits) count as an empty input box; any other text is your draft.
- A `cursor-agent` session is told apart (Cursor or Grok) by the program actually running, and an agent stopped with Ctrl-Z on the same tty no longer makes the agent in front ambiguous (Ghostty 1.4, WezTerm, kitty).
- Claude Code: a list with its own cursor drawn under the model picker's hint line (another dialog's `❯ 1. Yes`) means the picker is not the open list, so nothing is confirmed there.
- Windows: moving the cursor in Codex's effort list could reach Codex as Esc instead of an arrow key, which closed the list. Repeated arrow keys are now sent together.
- Claude Code: the effort is read only from the open model picker, so an effort quoted in the conversation is not taken for the model's effort.
- Logs: rows and step names read from the screen are no longer written to the log.
- Checked versions: Claude Code 2.1.334 and 2.1.335, Codex 0.172.0 and 0.173.0, Grok 2.0.9, Antigravity 1.5.20 and 1.5.23, OpenCode 2.4.3.

## 0.2.24

- Settings: a preset's collapsed line shows the model a Claude Code alias meant when this version of Slash Command was made, as in `Claude Code opus (Opus 5.5)`, and the model menu reads "always the newest Opus (Opus 5.5 when this version of Slash Command was made)". The alias is still what is sent, so Claude Code moves to a newer model as soon as it has one; only this note waits for the next version of Slash Command, and an older Claude Code may still mean an older model.
- Settings: the Claude Code model menu also lists the full names `claude-fable-5-2`, `claude-opus-5-5`, `claude-sonnet-5-5` and `claude-haiku-5-5`, for a preset that should stay on one version. An Orca chat that offers only the aliases refuses a full name.

## 0.2.23

- Restoring an agent's defaults preserves symbolic links and changes other sessions made to JSON settings, including a change from a boolean to a number.
- In a split Ghostty window, switching stops when the focused pane cannot be identified. Ghostty also reads a fresh screen before confirming a command's result. Orca checks the terminal handle and its execution host before treating defaults as local.
- The CLI rejects socket and agent options that do not apply to the selected target and reports warnings when an effort setting or defaults restoration did not take effect.
- When tmux is running an unsupported session, its name is shown in the notice and omitted from the log.

## 0.2.22

- Settings: **Refresh Model Lists** fills the Cursor Agent and Antigravity model menus with what those agents offer you now. It runs `cursor-agent models` and `agy models` on your Mac (the commands `slashcommand run` already uses) only when you press it; they ask their own service with your existing sign-in, and no prompt is sent. The names are kept in `model-lists.json` next to the presets file, and the line under the button says how many each agent listed, or why one could not be read. An agent whose list could not be read keeps the list from its last refresh; before its first refresh, the built-in list is used. Adding Cursor Agent or Antigravity to a preset still starts on Grok 4.7 or Gemini 4 Argon.
- Antigravity: Settings offers `xhigh` (Gemini 4 Neon and Hydrogen list XHigh), and `slashcommand run` matches a preset's `xhigh` to an `XHigh` or `Extra High` row. Models whose name ends in a bracket that is not an effort level, such as `Orchestrator (Neon)`, are now separate models.
- Safety: the "No network" rule now names this one exception. Slash Command itself still opens no connection.

## 0.2.21

- Settings: the model menu brings the Cursor Agent and Antigravity lists up to the models those agents offer today (Cursor Agent: Claude Fable 5.2 in place of 5.1, plus Claude Sonnet 5.5 and Gemini 4 Argon; Antigravity adds Gemini 4 Neon, Carbon and Hydrogen). Codex and Grok already take their lists from what those agents keep on disk.
- Settings: Claude Code's `fable`, `opus`, `sonnet` and `haiku` read "always the newest Opus" and so on in the model menu. They are aliases that Claude Code resolves to the newest model of that family, so they show no version and never need updating.
- Claude Code: an alias such as `opus` picks the newest model of that family in a window too low to show the whole model picker. When the only row on screen was an older one (`Opus 5` with `Opus 5.5` folded away above it), that older row was picked.
- Presets: a first launch starts Codex on `gpt-6.2-astra` and `gpt-6.2-sol` instead of `gpt-6-astra` and `gpt-6.1-sol`. Existing presets are not changed.

## 0.2.20

- Orca: a workspace in a paired Orca environment (another computer, such as a Windows PC paired with `orca environment add`) is refused with "this Orca workspace runs on another computer that Orca is paired with". Its terminals are not in this computer's Orca lists, so the shortcut was refused with "the Orca tabs on screen do not line up". Switching there is not supported.
- Orca: in a workspace on an SSH host (not checked on a real one), Grok, Cursor Agent, Antigravity and OpenCode switch only with `keepDefaults` off. They save the choice as their default on that host, where the app cannot put it back. Claude Code and Codex are unchanged; they switch for the session only.
- Notices: a switch that worked no longer shows a notice; the agent's own screen shows the new model. A refused or failed switch, one waiting for your Enter, one with nothing to change, one with a warning and one where Claude Code's model picker said the new model has no effort levels for the preset's effort still do, and on Windows so does the first Orca switch (its wait-after-changing-tabs hint). **Show a notice after each switch** in Settings (`successNotice` in the presets file; on Windows only there) brings the old notice back. VoiceOver still announces each switch.
- Settings: **Settings…** opens the window on the Space in front, also over a terminal in full screen. It used to come up on the desktop Space where it was first shown, so nothing seemed to happen.

## 0.2.19

- Orca: a terminal with its own title works when two other tabs share a title. Orca can give a Claude chat and a Claude terminal the same name (both from the same first message), and every tab of that workspace was refused with "the Orca tabs on screen do not line up". Only the tab in front has to have a title of its own now. When it does not, the notice says another tab has the same title and to rename one of them.

## 0.2.18

- Presets: a first launch no longer copies presets from `~/.config/modelswitch` or `~/.config/gear`, the folders of the app's names before its first release. With no presets file, the app starts with its three unnamed starter presets. A leftover file from those days had brought back presets named in another language on a fresh install.

## 0.2.17

- Orca: hotkeys no longer fail with "Could not read the Orca terminal list" followed by the start of Orca's answer. Orca cuts each terminal's preview to its last 300 characters counted in UTF-16, so a preview that started inside an emoji carried half of it, and the app rejected Orca's whole terminal list until that terminal printed something new. Half an emoji is now read as a replacement character. If Orca's answer still cannot be parsed, the notice says so instead of quoting it.

## 0.2.16

- Orca on macOS: when the tab strip or the open workspace cannot be read, the refusal now says to wait a moment and press again if Orca has just opened or rearranged the window. Orca can take several seconds to finish drawing a new chat tab; 0.2.15 blamed an Orca update instead.
- Release zip: no longer carries extended attributes as `._` files. Unpacking it with `unzip` put them inside the app and broke its signature; Finder and `ditto` were not affected.

## 0.2.15

- Orca on macOS: terminal shortcuts work again when a chat tab is open alongside the terminal.
- Orca on macOS: switch models and effort in Claude and Codex chat tabs. Orca applies the verified settings from the next message in that chat.

## 0.2.14

- Orca: the check after each Orca start waits while the display is asleep or the screen is locked, and runs once the screen has been on and unlocked for half a minute without a sleep or lock in between. Orca hides its tabs from Accessibility while the screen is off, so 0.2.13 logged "tabs NOT readable" for a Mac that was only locked.

## 0.2.13

- Orca: when an Orca update changes something the app reads, it now shows in the log at the next Orca start, not first as a refused hotkey. A minute after Orca starts, the app looks up the visible terminal once the way a hotkey does, without sending anything, and logs whether a hotkey would work; if not, it looks once more two minutes later.
- Orca: every refused hotkey adds a line `orca read: …` under the failure in the log, with Orca's version, what the app concluded and what it saw (windows, elements, tabs, active marks, groups, sidebar rows, whether the web page was there). `where` and `doctor` print the same line. Both lines hold counts only, never a tab title or any other screen text.

## 0.2.12

- Orca 1.4.259: the first hotkey after Orca starts works again. This Orca takes 12 to 46 seconds, not one or two, to make its tabs readable after it is first asked, so a hotkey pressed then was refused with "could not tell which Orca tab is on screen (an Orca update may have changed its tab strip)" — on a Mac in use, even five hours after Orca started, because the hotkey was the first to ask. The app now asks as soon as Orca comes to the front, and keeps asking each second while Orca, still starting, refuses. If a hotkey still lands in that gap, the notice says Orca is still getting its tabs ready and to press again shortly.

## 0.2.11

- Orca: tabs split into groups work on screen. 0.2.10 looked for a focus mark that Orca leaves out of what Accessibility can read, so every workspace split into groups was refused with "the Orca tabs on screen do not line up". The app now reads the accent underline Orca draws under the focused group; a group with another group below it has no underline, and it is recognised as the one group that cannot show it. Tested on a Mac with two and three groups, side by side and stacked, and a Claude session switched in the focused group.
- Orca: right after Orca starts showing its window to Accessibility, the first read can find no tabs at all. The app now reads again for up to 1.2 seconds before saying "could not tell which Orca tab is on screen".

## 0.2.10

- Orca: hotkeys work when a workspace's tabs are split into groups side by side. Orca marks the active tab of every group the same way, so the app saw two active tabs and said "could not tell which Orca tab is on screen". Orca's list of the workspace's tabs now says how the groups are laid out, the screen shows which group has focus, and the hotkey goes to the active tab of that group when both agree.
- Orca: workspaces with file or chat tabs open work too. The strip must still match Orca's list exactly, including which tab is active in every group, and a terminal's title must appear only once; when it does not, for example because you switched tabs at that moment, nothing is sent and the notice says the tabs did not line up.

## 0.2.9

- Orca: hotkeys work in a workspace with a browser tab open. Orca's own list of the workspace's tabs now tells the app which tabs in the strip are terminals, so a terminal next to a browser tab is no longer refused with "match no workspace's terminals". With the browser tab in front, nothing is sent. Workspaces with file tabs open, and workspaces whose tabs are split into groups side by side, can still be refused: Orca does not always list those tabs in a way the app can line up with the strip.

## 0.2.8

- The notice that appears after a hotkey shows its whole title on up to three lines instead of cutting it off with "…". Long titles were cut in every language, among them the English "Device Control and Data Access permission needed".
- Settings: when the presets file cannot be read, and when saving fails, the message is drawn in the normal text color with an orange warning icon. The orange text was hard to read (1.9:1 contrast on the light background).
- Settings: the explanations under Presets, Shortcut and About wrap onto more lines instead of being cut off with "…".

## 0.2.7

- Orca 1.4.257: hotkeys work again in Orca's translated interface. Orca now shows its interface in your language, and the tab strip's "Close tab" label is translated with it, so the app found no tabs and said "could not tell which Orca tab is on screen". The app now reads each tab's title and its close button by their place in the tab, not by the English words, in every language Orca offers.
- Orca: a tab the app cannot read, such as a pinned tab, is no longer skipped while the rest of the strip is matched. The hotkey sends nothing instead, so it can never reach a terminal that is not on screen.

## 0.2.6

- Orca 1.4.256: hotkeys work again. Orca changed how its tab strip marks the active tab, so the app could not see it and fell back to Orca's state database, which this Orca no longer updates when you switch. A hotkey then failed with "The frontmost Orca tab is not a terminal", or switched the model in a terminal you had left. The app now reads the new mark (and the old one) and never uses that database on a Mac.
- Orca on a Mac now needs Accessibility. Without it a hotkey sends nothing and opens the settings, instead of guessing from the stale database. The one-time "Turn on Accessibility … right after switching tabs" notice is gone.
- Orca on a Mac also needs its sidebar shown: the workspace marked as current there is the only one compared, so a hidden workspace with the same tab titles can never be picked. With the sidebar hidden, nothing is sent and the notice says so.
- Orca: a workspace with file, browser or chat tabs open is refused with a message saying so (before, the app guessed from the state database).

## 0.2.5

- Settings has an About section: the version, Report a Problem…, Questions and Ideas, and Release Notes. Report a Problem opens a new GitHub issue in the browser with the versions of Slash Command, macOS and the installed agents filled in; nothing else goes into it. GitHub receives those numbers in the page address when it opens; the issue is posted only when you submit the form. The menu has Report a Problem… too.
- Settings shows where the log file is, with Show in Finder.
- Windows: the tray menu has Report a Problem… (Slash Command's and Windows' versions filled in), and the tray icon's tooltip shows the version.

## 0.2.4

- The first time this version starts, it moves the log that an earlier version wrote (`slashcommand.log` and `.1`) to the Trash (deletes it on Windows): versions before 0.2.3 could write screen text into it. It happens once.
- Errors from tmux, kitty, WezTerm, osascript and Orca still quote what the command printed in the notification and on the command line, but the log file gets a placeholder instead, since that output can include window titles.
- Claude Code: "Switch model?" is accepted only when it is the dialog at the bottom of the screen, with no picker open; text shaped like it in the conversation is never answered. In Ghostty the dialog is read once more, past Ghostty's screen cache, right before Enter.
- Codex: the effort list for one model is no longer taken for that of a model whose name only starts the same way (GPT-6.1-Sol and GPT-6.1-Sol-Mini).
- When the screen cannot be read while a picker is being closed, the app stops instead of sending the rest of the cleanup keys. Grok stops erasing the draft when the screen cannot be read, and when the Antigravity effort slider shows no single selected step, the switch stops instead of setting only the model.
- A preset whose model is empty is refused before any key is sent, in the menu, the hotkeys and `slashcommand run` alike.
- Windows release: only a separate publish job can write to the repository; the build and tests run read-only.
- Docs: Orca on Windows can send a hotkey to the tab you just left right after a tab switch; which terminals check the focus before each write; how the end of a Claude Code effort range is found.

## 0.2.3

- `slashcommand apply` and `effort` refuse options they do not read, so `apply 2 --dry-run` no longer switches (only `run` has `--dry-run`). A repeated option, two target options, `--agent` or a socket option without a target option, and the Windows-only `--app` and `--console` on a Mac are refused instead of being ignored.
- Claude Code: when `~/.claude/settings.json` did not exist, the file that `/model` creates is removed again after the switch, so the default for new sessions stays as it was. An unreadable or non-JSON settings file stops the switch before any key is sent.
- The log file no longer holds text read from the screen or a window title: error messages quote it in the notification, and the log gets a placeholder instead. The log folder and files are private to you (0700 and 0600, also for those an earlier version made), and the CLI's log is rotated at 2 MB like the app's.
- Grok: a conversation line containing "not available" is no longer taken for Grok refusing the model.
- Presets whose model or effort contains a backslash or a C1 control character are refused before any key is sent.
- "Press Enter to confirm" stays on screen when a hotkey is pressed again while Claude Code asks to switch.
- Keys in the presets file that this version does not use (a misspelt name, say) are named in the menu and by `slashcommand list`.
- Settings shows the actual error sentence instead of a generic one.
- `slashcommand doctor --dump` writes its file with mode 0600 and says that it holds the screen and your draft.
- Windows: a background process that keeps a child's output open no longer blocks the tray app, and neither a reused parent process id nor a process list that ended early is trusted when finding the agent.

## 0.2.2

- Antigravity: a preset whose model is no longer offered is refused with the list of models the picker does offer, so you can fix the preset without opening the picker.
- Settings: the Antigravity model suggestions follow what Antigravity 1.4.5 offers (Gemini 4 Argon, Gemini 3.8 Flash, Claude Opus 5.5, Claude Sonnet 5.5).
- Antigravity 1.4.5 is on the checked list (`slashcommand doctor`).

## 0.2.1

- The presets file accepts `ctrl`, `alt`, `opt` and `cmd` as modifier names (`alt` is Option on a Mac), in any letter case.
- Korean: particles after names and values are attached and use the forms that fit either ending (`이(가)`, `을(를)`).
- Codex: the first switch in a fresh session works again. The welcome text's `/model - choose what model …` line was taken for the command popup, so Enter went out too early, the picker never opened and `/model` was left in the input box.
- Ghostty + Claude Code: the second command (`/effort`) is sent only after a fresh screen shows the input box again, preventing Enter from reaching a dialog that opened in between.
- A timed-out switch no longer quotes unrelated conversation output in the error message or log; only a reply directly below our command is quoted.
- Presets whose model or effort contains a control character are refused before any key is sent.
- Antigravity: the confirming Enter is sent only after re-reading the picker and seeing the cursor on the wanted row.
- tmux: a pane in copy mode (or any other mode) is not written to.
- iTerm2: lines that wrap early because a wide character does not fit at the end of a row are counted correctly.
- A child process that leaves a background process holding its output no longer blocks the app.
- Restoring Grok, Cursor, Antigravity and OpenCode defaults keeps symlinks and file permissions; an unparseable JSON defaults file stops the switch before any key is sent.
- `slashcommand`: a target option without a value, an unknown option, an unknown `--agent` name or a non-positive `--lines` is an error instead of falling back to the frontmost session; `--dump` reports a failed write.
- Unrecognized modifier names in the presets file are reported in the menu; saving more than nine presets is refused.
- Menu: the unsupported-app header names all supported terminals; the permission button says it opens System Settings.
- VoiceOver: notices are announced, and icon-only buttons and unlabeled fields in Settings have labels.
- Windows: a CI workflow builds and tests on every pull request and push to main; the release workflow runs the tests before packaging.

## 0.2.0

- **Windows app.** A tray app for Windows 11 (x64): Shift+Alt+1 … 9 and Shift+Alt+= / - while Windows Terminal, Orca or WezTerm is in front, a notice that never takes focus, and a tray menu with the presets. Download `Slash-Command-Windows-x64.zip`.
- The command line tool runs on Windows too, with `--app windowsterminal`, `--console <pid>`, `--app orca` and `--wezterm <pane>` targets.
- On Windows, child processes start without a console window.

## 0.1.0

First public release.

- Hotkeys `⇧⌥1` … `⇧⌥9` switch the frontmost agent to a preset's model and effort. `⇧⌥=` and `⇧⌥-` change the effort only.
- Agents: Claude Code, Codex, Grok, Cursor Agent, Antigravity, OpenCode.
- Terminals: Ghostty, Orca, iTerm2, WezTerm, kitty, and tmux inside Orca, iTerm2, WezTerm and kitty.
- Settings window for presets, modifier keys and permissions.
- Command line tool `slashcommand` (`apply`, `effort`, `run`, `where`, `doctor`, `list`, `plan`).
- Nine interface languages.
