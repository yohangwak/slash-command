# Slash Command

**Switch your coding agent's model and effort with one hotkey, without leaving the conversation.**

[한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [Español](README.es.md)

**[Download for macOS](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command.dmg)** · macOS 13 or later · Apple silicon and Intel  
**[Download for Windows](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command-Windows-x64.zip)** · Windows 11 · x64

![Pressing a hotkey switches Claude Code between Sonnet, Fable and Opus and raises the effort, with a notice for each change](docs/assets/demo.gif)

Slash Command is a macOS menu bar app and a Windows tray app. Press **⌥⌘1 … ⌥⌘9** (**Shift+Alt+1 … 9** on Windows) in your terminal and the agent in the frontmost session switches to that preset's **model + effort**. **⌥⌘=** and **⌥⌘-** move the effort one level up or down.

It works with **Claude Code, Codex, Grok, Antigravity and OpenCode**, in **Ghostty, Orca, iTerm2, WezTerm and kitty** on macOS and **Windows Terminal, WezTerm and Orca (1.4.254 and earlier)** on Windows.
On macOS, it also supports **Orca's Chat UI** and **T3 Code's Chat UI** for all five agents (Claude Code, Codex, Grok, Antigravity and OpenCode).

- **One keystroke** instead of typing `/model`, finding the row, and setting the effort.
- **Mid-conversation.** Whatever you were typing stays in the input box.
- **This session only.** The defaults for your new sessions stay as they were. (OpenCode 2.4 keeps one effort per model and applies it to running sessions, so there the effort you pick stays saved for that model. See [Agents](docs/agents.md#notes-per-agent).)
- **One number, every agent.** Preset 1 can mean Opus in Claude Code and a GPT model in Codex. The app looks at which agent is in front.
- **Careful by design.** It sends keys only when it can see the agent's input box, and it stops when it is unsure.

## Install

### macOS

Requires macOS 13 or later.

1. Download [**Slash-Command.dmg**](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command.dmg).
2. Open it and drag **Slash Command** onto **Applications**.
3. Open Slash Command from your Applications folder. A `/` key icon appears in the menu bar.
4. Open **Settings…** from that icon and use the **Permissions** box at the top. Its buttons open the right pane of System Settings for you.

**With Homebrew**, replace steps 1 and 2 with:

```sh
brew install --cask yohangwak/tap/slash-command
```

This also links the command line tool as `slashcommand`.

The permissions in step 4:

| Permission | Why |
|---|---|
| **Accessibility** (macOS 27 lists it as *Device Control and Data Access*) | Reading the Ghostty screen, seeing which Orca tab is on screen, switching T3 Code chats, and checking that iTerm2's Broadcast Input is off |
| **Automation** (Slash Command → Ghostty, Slash Command → iTerm2) | Typing into the terminal. macOS asks the first time you press a hotkey there |

WezTerm and kitty need neither, and Orca and T3 Code need only Accessibility. kitty needs its remote control turned on. See [Terminals](docs/terminals.md).

To start it at login, turn on **Open at login** under **General** in Settings.

<details>
<summary>Build from source</summary>

```sh
git clone https://github.com/yohangwak/slash-command.git
cd slash-command
./scripts/build-app.sh --install   # builds, copies to ~/Applications, links ~/.local/bin/slashcommand if that folder exists
```

You need the Swift toolchain (Xcode or the Command Line Tools). Without a signing certificate the build is ad-hoc signed, and macOS asks for the permissions again after every rebuild.

</details>

### Windows

Requires Windows 11 on x64.

1. Download [**Slash-Command-Windows-x64.zip**](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command-Windows-x64.zip).
2. Right-click it, choose **Extract All…**, and extract it to a folder you keep, for example `%LOCALAPPDATA%\Programs`.
3. Open **Slash Command.exe** in the extracted **Slash Command** folder. A `/` key icon appears in the notification area. It may be hidden under the **^** arrow.
4. To start it at login, click the icon and choose **Open at login**.

The Windows app is not code-signed yet, so SmartScreen may say "Windows protected your PC" the first time. Choose **More info**, then **Run anyway**. Each release lists the zip's SHA-256 in `Slash-Command-Windows-x64.zip.sha256`.

No permissions are needed. The command line tool `slashcommand.exe` is in the same folder.

## Use

| Keys | What happens |
|---|---|
| `⌥⌘1` … `⌥⌘9` | Switch the frontmost agent to that preset's model and effort |
| `⌥⌘=` / `⌥⌘-` | Keep the model, raise or lower the effort one level |

The agent shows the new model on its own screen. A small notice at the bottom of the screen appears when a switch is refused, fails, waits for your answer or comes with a warning; to see one after every switch too (what the agent answered, for example `Opus 5.6 · high`), turn on **Show a notice after each switch** in Settings (on Windows, set `"successNotice": true` with **Open presets file** in the tray menu). The hotkeys are active only while a supported terminal is in front, so the same keys keep their usual meaning in other apps. You can change the default modifier keys or click any preset or effort shortcut badge in Settings to record a custom shortcut.

The menu bar icon shows the agent in the frontmost session and what each preset would do for it.

**On Windows** the keys are **Shift+Alt+1 … 9**, **Shift+Alt+=** and **Shift+Alt+-**, and the tray icon's menu shows the same. In Windows Terminal, Shift+Alt+= and Shift+Alt+- are also its "Duplicate pane" keys; while Windows Terminal is in front, Slash Command takes them. To leave them to Windows Terminal, set `"effortKeys": false` or other `modifiers` in the presets file.

## Presets

Edit presets under **Settings… → Presets**, or edit `~/.config/slashcommand/presets.json` directly. On Windows the file is `%USERPROFILE%\.config\slashcommand\presets.json`; choose **Open presets file** in the tray menu. Windows has no settings window yet.

```json
{
  "version": 1,
  "slots": [
    { "claude": { "model": "opus",   "effort": "high" }, "codex": { "model": "gpt-6.3-astra", "effort": "high" } },
    { "claude": { "model": "sonnet", "effort": "high" }, "codex": { "model": "gpt-6.2-sol", "effort": "high" } },
    { "name": "Overnight", "claude": { "model": "fable", "effort": "max" } }
  ]
}
```

A preset number is an intent. Each preset holds one entry per agent, and a hotkey uses the entry for the agent that is in front. A preset with no entry for that agent does nothing there. See [Presets](docs/presets.md) for every key.

## Command line

The app ships a command line tool with the same switching logic. Homebrew links it as `slashcommand` for you. If you installed from the disk image, the tool lives inside the app bundle, so link it once:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf "/Applications/Slash Command.app/Contents/MacOS/slashcommand-cli" /usr/local/bin/slashcommand
```

On Windows, `slashcommand.exe` is next to `Slash Command.exe`. Add that folder to your `PATH` to call it as `slashcommand`.

Then:

```sh
slashcommand list              # the presets
slashcommand where             # the frontmost terminal and its agent
slashcommand doctor --screen   # check the target, screen reading and input box; sends nothing
slashcommand apply 2 --trace   # apply preset 2 and print the time per step
slashcommand run 2 claude      # open a new session with preset 2
```

## What is supported

| Terminal | Notes |
|---|---|
| Ghostty | Needs Accessibility and Automation. tmux inside Ghostty needs Ghostty 1.4 |
| Orca | Accessibility, to see which tab is on screen. Keep the sidebar shown |
| T3 Code | Chat UI only. Needs Accessibility (no keystrokes). Built-in terminal drawer is not supported |
| iTerm2 | Needs Automation, and Accessibility to check Broadcast Input |
| WezTerm | No setup |
| kitty | Turn on remote control first |
| tmux | Inside Orca, iTerm2, WezTerm, kitty and Ghostty 1.4 |

Terminal.app and the VS Code terminal are not supported.

On Windows:

| Terminal | Notes |
|---|---|
| Windows Terminal | No setup. A pane opened from outside Windows Terminal (a shell started from the Start menu that Windows hands to Windows Terminal) is not supported |
| Orca | No setup. Orca 1.4.254 and earlier only (1.4.255 and later are refused on Windows because Orca stopped updating the legacy state row) |
| WezTerm | No setup. Panes that run WSL, tmux or SSH are not supported. Grok, Antigravity and OpenCode switch there only with `keepDefaults` off |

Windows running as administrator, WSL, tmux, Warp and the VS Code terminal are not supported on Windows. OpenCode switches on Windows only with `keepDefaults` off.

Slash Command drives each agent's own model picker by reading the screen, so it depends on the text those pickers show. When an agent changes that text, switching stops and sends nothing further. `slashcommand doctor` tells you when the version you run has not been checked. The versions checked so far are listed in [Agents](docs/agents.md#versions).

## Privacy

Slash Command makes no background network connections. It reads the terminal screen only to decide what to send. Its log (`~/Library/Logs/SlashCommand/slashcommand.log` on macOS, `%LOCALAPPDATA%\SlashCommand\Logs\slashcommand.log` on Windows) records the keys you pressed, the result and the timings. It never records what was on the screen. Report a Problem… in Settings or the menu opens a GitHub issue form in your browser with version numbers filled in (Slash Command, the system and your agents). GitHub receives those numbers in the page address when it opens; the issue is posted only when you submit it. Two actions use the network only when you press them: **Refresh Antigravity Models** in Settings runs `agy models` on your Mac (signed in as you; no prompt is sent), and **Check for Updates…** makes a single plain GET request to GitHub's public latest-release endpoint (`api.github.com/repos/yohangwak/slash-command/releases/latest`) with no cookies or user data and opens the release page only if you choose to.

## Documentation

- [Presets](docs/presets.md): the presets file and opening new sessions with `run`
- [Terminals](docs/terminals.md): setup and limits for each terminal, and tmux
- [Agents](docs/agents.md): how each agent is switched and what happens to its defaults
- [How it works](docs/how-it-works.md): detection, the picker, confirmation dialogs, timings
- [Safety and limits](docs/safety.md): the rules the app follows before it sends a key
- [Development](docs/development.md): building, testing, adding a language

## Languages

The app follows your system language. It ships in English, Korean, Japanese, Simplified Chinese, Spanish, French, German, Portuguese and Arabic. Every language except English and Korean is machine translated, and corrections are welcome.

## Contributing

Bug reports, fixes for new agent versions and translation corrections are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)

Slash Command is an independent project. It is not affiliated with Anthropic, OpenAI, xAI, Google, OpenCode, or the makers of the terminals it supports. Their product names are used only to describe compatibility.
