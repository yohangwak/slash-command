# Safety and limits

Slash Command types into a terminal where an agent may be holding a permission prompt, an approval dialog, or a running task. A stray Enter there can accept something you did not choose. These are the rules it follows.

## Rules

- **Only the agent in front.** The agent must be the terminal's foreground job. An agent stopped with Ctrl+Z or started with `&` keeps its terminal, and its last screen can stay above the shell prompt, so it is never the target. Where the app knows the agent's process (every terminal except Ghostty 1.3 and Orca workspaces on another computer), it checks before each write that the same process is still in front. Ghostty 1.3 does not tell the terminal's tty: the title and folder only name a candidate, and the terminal's own screen has to show that agent's input box.
- **No visible input box, nothing sent.** The test is "the input box is visible", not "no dialog is open". An Enter sent while a permission or approval dialog is up would press that dialog's default choice.
- **Cannot read the screen, nothing sent.** There is no path that sends without checking first.
- **No decisions on a stale screen.** In Ghostty the first decision is made only on a screen newer than Ghostty's half-second cache.
- **Read and write the same terminal.** Where the app checks the focus (Ghostty, iTerm2, Windows Terminal, WezTerm on Windows), it checks before each write that the focus is still on the terminal it read, and does not write if it moved. Where keys go to a pane by its id (Orca, tmux, kitty, WezTerm on macOS), the app reads and writes that one id, so a focus change cannot redirect them.
- **Orca chats use no keys.** The tab strip must match the workspace's tab order and focus, and the active chat's title must match only its own tab. The app writes only `model` and `effort` for that chat through Orca's runtime. It reports success when Orca reads those values back as saved for the chat's next message. After any failure it stops writing.
- **Esc only while the picker the app opened is on screen.** In a working agent, Esc interrupts the task.
- **Pickers and input boxes count only at the bottom of the screen.** A picker is recognised only when the last line is that picker's own hint line (`s to use this session only`, `esc back`), reading upward from there. Text in the conversation that looks like a picker is never read. Approval dialogs use numbered rows too, but their hint text differs. One exception, only for a picker the app has just opened itself: when the window is too short to show the hint line, a picker title within the last 12 lines with a cursor row below it is closed with Esc, and nothing is chosen.
- **In a terminal, success means the agent's answer to the command just typed.** A changed settings file is not proof, because other sessions write that file too.
- **No wrapping around.** An effort step is not sent at the end of the range, because some versions of Claude Code's picker wrap to the other end (2.1.289 does, 2.1.296 does not). A preset moves the effort in the direction of the target level for the same reason. In Claude Code the app confirms only when the cursor is on the model in use (`✔`). Claude Code does not show how many effort steps a model has, so for a model with fewer steps the last step can cross over once; the app sees that, moves it back and reports that it is at the end.
- **The notice quotes the agent.** The result text is read from the line under the last command, or from the notice line above the input box while the agent works. Older result lines still on screen are not read.
- **No network.** The app opens no connection. The one exception is started by you: **Refresh Model Lists** in Settings runs `agy models` (the same command `slashcommand run` uses), and that tool asks its own service with your sign-in. No prompt goes with it, nothing of the app's is sent, and the names it prints are saved next to the presets for the Antigravity model menu. Report a Problem… and the other links in Settings hand an address to the browser. Report a Problem's address carries version numbers only (Slash Command's, the system's and the agents'); GitHub receives them when the page opens, and the issue is posted only when the person submits the form.
- **Screen text is never logged.** Prompts, code and secrets are on that screen. The log holds the keys pressed, the preset, the result sentence and the timings. For Orca it also holds counts from reading the tab strip (windows, elements, tabs, active marks, groups, sidebar rows, whether a web page was there) and Orca's version — never a title or an id.
- **When unsure, stop.** If the wording on screen has changed or the model row is missing, the app sends no key, or closes only the picker it opened. It does not try other keys to see what happens.

Narrow windows are handled: rows whose description wraps to the next line are read at 62 and 58 columns, and Codex down to 38 columns.

## Limits

- **Screen wording.** The app relies on the English text the agents show. A change in that text stops switching. `slashcommand doctor` reports versions that have not been checked. See [Agents](agents.md#versions).
- **Orca internals.** The visible tab comes from Orca's tab strip (Accessibility) on a Mac and from its state database on Windows; writes go through its runtime socket. None of these is a public interface.
- **Orca with its sidebar hidden (Mac).** Nothing is sent: the sidebar's current workspace is what proves which workspace is on screen.
- **Orca without Accessibility (Mac).** Nothing is sent: since Orca 1.4.255 the state database row the app used to read no longer follows the visible tab, so that database cannot tell which tab is on screen. The active split of a split pane still comes from Orca's terminal list.
- **Orca on Windows.** Orca 1.4.255 and later split `workspaceSession` out of the legacy state-database row, so Slash Command refuses to send keys in those versions on Windows instead of targeting a stale tab. On Orca 1.4.254 and earlier, the app can target the previous tab while Orca's state database lags right after a tab switch (1.3 to 2.5 seconds, measured with Orca 1.4.220).
- **Ghostty and Codex.** A switch takes 3 to 4.6 seconds, because Ghostty's screen text is cached for half a second and no other accessibility attribute returns a fresher copy.
- **Between the read and the key.** The screen is read, then the key is written; it arrives some milliseconds to tens of milliseconds later. A dialog that appears in that gap (a permission prompt raised by a working agent) can get the key. Enter is sent only right after a read that shows the expected screen, but the gap itself cannot be closed.
- **iTerm2 Broadcast Input.** A few tens of milliseconds pass between the check and the write. Turning broadcasting on in that gap is not caught.
- **Claude Code, command form.** Claude Code answers `Set effort level to high` even for a model without effort levels (Haiku). The notice repeats what Claude Code said.
- **Several displays.** The notice appears on the main screen. Whether that is always the screen holding the terminal has not been checked.
- **Not supported:** Terminal.app, the VS Code terminal, Orca's floating terminal, workspaces in a paired Orca environment (another computer), tmux inside Ghostty 1.3, iTerm2's tmux integration mode, and agents inside GNU screen, zellij, or another nested pty in Orca (only tmux is followed).

Per-terminal and per-agent limits are in [Terminals](terminals.md) and [Agents](agents.md).
