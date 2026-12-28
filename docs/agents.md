# Agents

A preset holds one entry per agent. The app uses the entry for the agent in the frontmost session and ignores the rest.

| Agent | How it is switched | Defaults for new sessions | Typical time |
|---|---|---|---|
| Claude Code | `/model` picker: move to the model row, set the effort, confirm with `s` (this session only) | Not touched | 0.1 – 0.35 s in Orca |
| Codex | `/model` picker, confirm with `s` (this session only) | Not touched | 0.15 – 0.3 s in Orca |
| Grok | One line: `/model <model> <effort>` | Grok saves two keys under `[models]` in `~/.grok/config.toml`. The app puts them back | about 0.35 s |
| Antigravity | `/model` picker cursor and the Effort slider (←/→) | Antigravity saves `model` in its `settings.json`. The app puts it back | about 0.5 s |
| OpenCode | `/models` dialog filtered by "name + provider", then `/variants` | OpenCode saves `recent` (the model) and `variant` (one variant per model) in `model.json`. The app puts them back; with OpenCode 2.4 only `recent`, see below | 0.4 – 0.7 s (2.x: 1.1 – 2.4 s) |

Times are measured in Orca or tmux. Other terminals add their own cost. See [Terminals](terminals.md).

## "This session only"

Claude Code and Codex have a way to confirm a choice for the current session only.

- **Codex:** the app always uses it, whatever `keepDefaults` says.
- **Claude Code, picker:** with `keepDefaults` on, which is the default, the app confirms with `s` (this session only) and `~/.claude/settings.json` is not touched. With it off, the app confirms with Enter, which also saves the choice as the default for new sessions.
- **Claude Code, commands:** when the picker has no row for the model, and always in Ghostty, the app types `/model X` and `/effort Y` instead. Those commands also write the default for new sessions into `~/.claude/settings.json`. With `keepDefaults` on, the app captures the file before the first command and afterwards restores only the default entries, as below; with it off, the new defaults stay.

The other three agents save the choice as the default for new sessions. With `keepDefaults` on, which is the default, the app restores **only the model keys that agent just wrote** to the values they had before the switch. Every other key in the file is left alone, including changes another session made to them in the meantime. The running session keeps its new model.

One case is not protected: if another session changes those same model keys during the second or two a switch takes, the restore puts the earlier values back over that change.

- If the defaults file did not exist before the switch, the keys are removed again afterwards.
- If the file exists but cannot be read, the app does not know what to restore, so it sends nothing.
- OpenCode's file location follows the session's own `XDG_STATE_HOME`. If the app cannot narrow that down, it stops. On Windows the app cannot read another process's `XDG_STATE_HOME`, so OpenCode switches there only with `keepDefaults` off.
- Turn `keepDefaults` off to let the switch change the defaults too.

## When the app sends nothing

Claude Code and Codex need only a visible input box. They can be switched while they work, and the app sets your draft aside and brings it back; see [How it works](how-it-works.md).

Grok, Antigravity and OpenCode are switched only when the input box is empty and the agent is idle. If you have text in the box, or the agent is working, nothing is sent.

Each of those three marks "working" differently, and the app reads that marker:

| Agent | Working marker |
|---|---|
| Grok | `Ctrl+c:cancel` in the hint line, or a status line above the input box (`⠹ … [stop]`) |
| Antigravity | `esc to cancel` in the hint line |
| OpenCode | `esc interrupt` under the box |

After typing a command, the app checks that the text is visible in the input box before it sends Enter. If the text did not arrive, it stops.

In Orca, only foreground agents on that terminal's own tty (or inside tmux) are targeted; agents running inside GNU screen, zellij, or another nested pty are refused.

## Versions

Slash Command reads each agent's screen, so a new agent version can change what it sees. These versions have been checked on a real session:

| Agent | Checked |
|---|---|
| Claude Code | 2.1.283, 2.1.288, 2.1.289, 2.1.291, 2.1.292, 2.1.296, 2.1.334, 2.1.335, 2.1.337, 2.1.340, 2.1.341, 2.1.345, 2.1.358 |
| Codex | 0.156.0, 0.160.0, 0.160.1, 0.162.0, 0.172.0, 0.173.0, 0.174.0, 0.175.0, 0.180.0 |
| Grok | 1.0.46, 1.0.50, 2.0.9, 2.0.15, 2.0.25 |
| Antigravity | 1.3.1, 1.3.3, 1.4.5, 1.5.20, 1.5.23, 1.5.24, 1.6.4 |
| OpenCode | 1.18.35, 1.19.6, 2.0.25, 2.4.3, 2.4.4, 2.5.1 |

`slashcommand doctor` reports the installed and running versions and flags any that are not on this list. An unchecked version is not known to be broken. If its screen text has changed, switching stops instead of guessing.

## Notes per agent

**Claude Code.** After a reply, changing the model or effort brings up a confirmation dialog. See [How it works](how-it-works.md#claude-codes-confirmation-dialog). In a low window the picker folds rows into `… +N models`; the app moves the cursor to the top and walks down to find the row, which takes 2 to 3.5 seconds in a 14-line window. In an 11-line window the picker's hint line is cut off; the app closes the picker and uses the command form for presets, and reports "the window is too low" for effort changes.

**Codex.** The order of models in the picker is computed from `~/.codex/models_cache.json`. The tenth model onward cannot be chosen with a number key. In a pane as narrow as 38 columns the picker's lines wrap; the app joins neighbouring lines.

**Grok.** In windows of 20 lines or fewer the hint line does not change while Grok works, so the status line above the input box is used instead. Grok Build 2.0 asks for the speed (Standard or Fast) after the model; the app keeps the speed the session had. Its model list comes from `~/.grok/agent-host/models_cache.json`. The Grok 2.0 installer can also create `agent` and `cursor-agent` commands (Cursor CLI was merged into Grok Build); the app treats an `agent` or `cursor-agent` process backed by `~/.grok` as Grok. In Orca, Grok's input row reaches the app without its text, so the app puts Orca's copy of the typed text back before deciding the box is empty.

**Antigravity.** After long output the input box is sometimes not redrawn until Ctrl+L. The app then reports that the input box is not visible and stops. Antigravity 1.5 shows its state (`READY`, or a working state) on the box's top border; the app switches only on `READY`. The Homebrew `antigravity-cli` cask runs the agent as `antigravity`, which is recognised too.

**OpenCode.** OpenCode 2.4 applies a change to `model.json` to sessions that are running, so putting the variant back would turn the session you just switched back to its old variant. With OpenCode 2.4's dialogs the app therefore leaves the variant it chose saved for that model, as OpenCode does when you choose a variant yourself, and puts back only the model new sessions start on. After putting it back the app checks the model line again and reports a switch that did not hold. OpenCode 2.4 marks the cursor row with `┃` and the current model with `▪`; the app moves by that cursor and checks it is on the wanted row before pressing Enter. In earlier versions the cursor in the model list is shown by colour only, which the app cannot read. It counts down from the top of the filtered rows to the row that equals the preset, then checks that the model line under the input box matches. With a single provider, OpenCode 2.x filters by model name only and shows no provider column; the app first works out the provider from the dialog and picks by name only when the preset ends with that provider. A model without variants (Big Pickle, for example) shows "No variants available"; the preset sets the model and says so.
