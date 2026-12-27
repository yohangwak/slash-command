# Terminals

The hotkeys work when one of these apps is in front: **Ghostty, Orca, T3 Code, iTerm2, WezTerm, kitty**. They also follow **tmux** running inside Orca, iTerm2, WezTerm, kitty or Ghostty 1.4.

Not supported: Terminal.app, the VS Code terminal, Orca's floating terminal, T3 Code's built-in terminal drawer, and tmux inside Ghostty 1.3.

| Terminal / App | Accessibility | Automation | Other setup | Typical time for a switch |
|---|---|---|---|---|
| T3 Code (Chat UI) | Yes | No | None | 0.3 – 0.5 s |
| Orca | Yes | No | None | 0.1 – 0.4 s |
| WezTerm | No | No | None | about 0.3 s |
| kitty | No | No | Remote control on | about 0.7 s |
| iTerm2 | Yes | Yes | None | 1.3 – 2.6 s |
| Ghostty | Yes | Yes | None | 1.2 – 4.6 s, see below |

## Ghostty

Slash Command reads the frontmost terminal's id, tty, title and folder over AppleScript, and reads the screen through Accessibility.

Ghostty hands out screen text that is up to half a second old (measured at ~540 ms on Ghostty 1.4.0). Every step that has to confirm what is on screen therefore costs half a second, which is why a direct Ghostty switch typically takes 2 to 3.5 seconds for Codex or Claude effort changes. For Claude Code presets the app uses the `/model` and `/effort` commands instead of the picker (about 1.2 to 3 seconds depending on whether the defaults file changes). If you want instant (~0.4 s) switching inside Ghostty 1.4, run your agent inside `tmux`: Slash Command detects the tmux client on Ghostty's tty and reads the pane directly without waiting for Ghostty's accessibility cache. See [How it works](how-it-works.md#when-the-picker-cannot-be-used).

Ghostty 1.4 tells each terminal's tty. The app then finds the agent running on that tty, so an agent started without a title or folder is found too, and a tmux client in front is followed into its pane. Ghostty 1.3 does not tell the tty: there the terminal's title and folder only name a candidate, and the switch goes ahead only when the terminal's own screen shows that agent's input box; tmux inside Ghostty is not followed. Nothing in Ghostty 1.3 shows whether the agent runs on this computer (it may be over ssh), so with keepDefaults on, Claude Code is switched with its picker instead of the commands, and Grok, Antigravity and OpenCode are not switched there.

## Orca

The app reads which tab is on screen from Orca's tab strip through Accessibility, matches it to Orca's terminal list, and writes through Orca's runtime socket, falling back to the `orca` command. None of these is a public interface. If their format changes, the app sends nothing instead of guessing.

Accessibility is required. Since Orca 1.4.255 the state database row the app used to read no longer follows the visible workspace and tab (first measured on 1.4.256), so the app uses the sidebar's current workspace on a Mac. Keep the sidebar shown with that workspace in view. The tab strip has to match the workspace's tabs exactly. When browser, file or chat tabs are open, or tabs are split into groups, the app also checks Orca's list of tab kinds, tab order and group focus. A hotkey goes to the active terminal or supported chat in the focused group. The app refuses the shortcut if the tab in front shares its title with another tab, because then it cannot be told apart; other tabs may share titles among themselves. Give them different names. If the screen and list disagree because you just switched tabs or groups, press again. Two workspaces with the same tab titles are told apart by the sidebar.

Workspaces in a paired Orca environment (another computer running its own Orca, added with `orca environment add`) are not supported. Orca's own runtime on this computer does not list, read or write their terminals; only the other computer's Orca does. The app reads the workspace's host from the sidebar and says so instead of sending. Workspaces on an SSH host have not been checked. Orca lists their terminals on this computer, marked with the host, so Grok, Antigravity and OpenCode, which save the choice as their default on that host where the app cannot put it back, switch there only with `keepDefaults` off.

On macOS, shortcuts work in Orca's Chat UI for Claude Code, Codex, Grok, Antigravity and OpenCode. The chat's model and effort are saved through Orca's runtime for your next message in that chat. A terminal tab switched into Chat view with Cmd+Shift+J still works like a terminal. In that view, Orca's model button can keep showing the previous model after a switch while the agent answers using the new one. The app cannot tell that view from the terminal view, so if you rely on that button, turn on **Show a notice after each switch** (`successNotice`) to see the model the agent confirmed.

## T3 Code

On macOS, shortcuts work in **T3 Code**'s Chat UI (`com.t3tools.t3code`) for Claude Code, Codex, Grok Build, Antigravity and OpenCode threads (both draft and started threads).

- Accessibility is required (`AXManualAccessibility`). No keystrokes are sent and no network connections are opened: Slash Command opens the composer's model picker via Accessibility actions, resolves the active provider tab (even when the picker opens on **Favorites**), selects the preset's model and reasoning effort, closes the picker, and reads the composer trigger label back to confirm.
- Non-chat routes (Welcome, Settings, PRs, Issues, Usage), multi-model compare pickers, already-open dialogs, and unsupported providers are refused without changing anything.
- **T3 Code's built-in terminal drawer is not supported.** Its terminal renders into a WebAssembly canvas whose screen cannot be read safely through Accessibility. If keyboard focus is inside the terminal drawer, Slash Command refuses instead of touching the chat above it; click the chat composer to switch the chat, or use Ghostty, Orca, iTerm2, WezTerm or kitty for terminal agents.
- Checked with T3 Code 0.1.15.

## iTerm2

The app finds the session of the frontmost window over AppleScript, writes with `write text … newline NO`, and reads with `contents`. macOS asks once whether Slash Command may control iTerm.

**Broadcast Input.** When Shell ▸ Broadcast Input is on, text written over AppleScript also goes to the other panes. Before every write the app reads that menu through Accessibility and sends only when "Send Input to Current Session Only" is checked. If broadcasting is on, or the menu cannot be read (for example right after launching iTerm2, before opening the Shell menu once so macOS populates its checkmarks), it sends nothing and says so. A gap of a few tens of milliseconds remains between that check and the write.

`contents` includes the scrollback, so the app keeps only the lines that are on screen now. It counts rows using the profile's "Ambiguous characters are double-width" setting. A setting changed for one session only (Edit Session…) cannot be seen, so the app accepts "the input box is visible" only when that holds for both widths.

Checked with iTerm2 3.7.7. tmux integration mode (`tmux -CC`) has not been checked.

## WezTerm

Nothing to set up. The app asks `wezterm cli` for the focused pane and its tty. With several WezTerm instances running, it uses the socket of the frontmost one.

## kitty

Turn on remote control in `kitty.conf`:

```
allow_remote_control socket-only
listen_on unix:/tmp/kitty
```

Or start kitty with `kitty --listen-on unix:/path`.

Any program that can reach that socket can type into kitty's windows and read their screens. If you do not want that, leave it off. The app then tells you remote control is off and stops.

The app does not guess the socket from the config file. It takes the socket the frontmost kitty process actually has open, so `--config`, `include`, `~` and environment variables in the address all work.

## tmux

When the frontmost pane of Orca, iTerm2, WezTerm, kitty or Ghostty 1.4 is running a tmux client, the app goes to the tmux pane that client is showing, and reads and writes through tmux.

- A pane in copy mode is not written to. The same applies to any other pane mode.
- A client suspended with `suspend-client` or Ctrl-Z is not followed. The screen is showing the shell.
- If the window has `synchronize-panes` on, the text would go to the other panes too. The app sends nothing and says so.
- In Orca, a tmux client counts as belonging to a terminal only when it was started in that terminal itself, not from inside a tmux pane.

## Naming a target yourself

The command line tool can address a terminal that is not in front, or one the hotkeys cannot find:

```sh
slashcommand apply 2 --tmux <pane> [--tmux-socket <name or path>] --agent claude
slashcommand apply 2 --kitty <window id> --kitty-socket unix:/path --agent codex
slashcommand apply 2 --wezterm <pane id> [--wezterm-socket <path>] --agent codex
slashcommand apply 2 --iterm <session unique id> --agent claude
slashcommand apply 2 --orca <handle> --agent claude
slashcommand apply 2 --app windowsterminal
slashcommand apply 2 --console <pid> --agent codex
slashcommand where --bundle com.mitchellh.ghostty   # as if that app were in front
```

## Windows

The Windows app supports **Windows Terminal, Orca and WezTerm**. Nothing needs to be set up, and no permission is asked for.

Orca is supported when installed in `%LOCALAPPDATA%\Programs\orca`.

| Terminal | How the pane is found | How keys are written | Not supported |
|---|---|---|---|
| Windows Terminal | The pane with keyboard focus (UI Automation), matched to the one console among Windows Terminal's shells that shows the same text | Key records written into that pane's own console by a helper process (`slashcommand.exe`). They reach that pane only, whichever pane has focus | A pane handed over from outside Windows Terminal, identical screens in two panes, Windows Terminal running as administrator |
| Orca | Orca's state database (the visible workspace and tab, Orca 1.4.254 and earlier) and its runtime named pipe | The same pipe | Orca 1.4.255 and later |
| WezTerm | `wezterm cli list-clients` of the frontmost WezTerm window | `wezterm cli send-text --no-paste` to that pane | Panes running WSL, tmux or SSH, and panes of SSH or mux domains |

- **Windows Terminal never receives synthetic keyboard input or window messages from the app.** Its window input follows focus and its "broadcast input" copies keys to every pane of a tab, so the app writes to the pane's console instead.
- **WezTerm** on Windows does not say which program runs in which pane, so the agent is told from the screen, and the app checks that an agent of that kind runs under that WezTerm window and that nothing there runs WSL, tmux, SSH or a container. Because it still cannot prove that the pane runs on this computer, Grok, Antigravity and OpenCode, which save the choice as their default, switch in WezTerm only with `keepDefaults` off.
- **Orca** on Windows has no tab strip reading; the visible tab comes from Orca's state database. Starting with Orca 1.4.255, Orca splits `workspaceSession` into parts and leaves the legacy `profile_state_documents` row stale (no longer updated at all in 1.4.302), so Slash Command refuses to send keys to Orca 1.4.255 and later on Windows instead of targeting a hidden tab. Earlier versions (1.4.254 and earlier) still use that state database, where a tab switch lags the window by 1.3 to 2.5 seconds (measured on a Mac with Orca 1.4.220) and a hotkey pressed in that time can go to the tab you just left. What would replace it, and what has to be measured first, is in [Orca on Windows](orca-windows-authority.md).
- In Windows Terminal, Shift+Alt+= and Shift+Alt+- are also the default "Duplicate pane" keys. While Windows Terminal is in front, Slash Command takes them.
