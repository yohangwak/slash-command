# Development

## Build and test

```sh
swift build
swift test                                  # needs Xcode; the Command Line Tools alone have no XCTest
./scripts/build-app.sh                      # dist/Slash Command.app
./scripts/build-app.sh --install            # also copies it to ~/Applications and restarts it
```

On macOS, the package has three targets: `SlashCommandCore` (all logic), `slashcommand` (command line tool) and `SlashCommandApp` (menu bar app). Tests live in `Tests/SlashCommandCoreTests`. Screen samples taken from real sessions are in `Fixtures`, and the agents' input boxes and pickers are imitated by fakes (`FakeClaude`, `FakePicker`, `FakeGrok`, `FakeAgy`, `FakeOpenCode` and the two newer-version fakes) in `Tests/SlashCommandCoreTests/Sim/`.

[`.github/workflows/macos-ci.yml`](../.github/workflows/macos-ci.yml) builds and tests on a GitHub-hosted macOS runner, and [`.github/workflows/windows-ci.yml`](../.github/workflows/windows-ci.yml) does the same on a Windows runner, for pull requests and pushes to main. Run `swift test` locally before opening a pull request anyway: it is faster and shows the failure first.

The fakes also feed a sweep (`SweepTests`). Each scenario is a switch run against a fake wrapped in `SimTerminal`, which numbers every call the app makes and, just before one chosen call, lets something happen to the terminal: a permission dialog appears, the agent exits or is suspended, an editor takes over, the screen goes blank or one read fails or a write throws, or the user types. The sweep repeats the run for every call number and every event, with no randomness and no real waiting, and checks the trace of reads and writes against the invariants in `Sim/TraceInvariants.swift` (no Enter, `s`, number or Esc sent into a dialog, shell or editor once the app has read that screen, Enter always sent alone, nothing written after a failed read or write, the draft and the defaults files put back). A defect the sweep finds today is kept as a strict expected failure, so fixing it turns the expectation into an error until it is removed. `Fixtures/manifest.json` says which agent, version and state each screen sample is; `FixtureMatrixTests` checks that no agent's reader sees its input box on another agent's screen, a shell, an editor or a pager, and `SimFidelityTests` checks that the readers classify each fake's screens the way they classify a real sample. When you add a screen sample, add its line to the manifest.

### Windows

The same package builds on Windows 11 with Swift 6.4 for Windows and the Visual Studio 2022 Build Tools (C++ workload and a Windows SDK). On Windows the targets are `SlashCommandCore`, `slashcommand`, `SlashCommandWin` (the tray app, a GUI-subsystem program) and `CWindowsTerminal` (UI Automation and console access in C).

```powershell
swift build
swift test
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\package-windows.ps1   # dist\Slash-Command-Windows-x64.zip and its .sha256
```

`package-windows.ps1` builds the release configuration and puts `Slash Command.exe` (the tray app), `slashcommand.exe`, the translations, the icon and the Swift runtime DLLs those two programs load into one folder. The zip runs on a PC without Swift installed.

## Trying a change

```sh
.build/debug/slashcommand plan 1 codex                                   # print the steps; runs nothing
.build/debug/slashcommand doctor --screen                                # what the app sees; sends nothing
.build/debug/slashcommand doctor --dump screen.json                      # save that screen for a test fixture (it holds the screen and your draft: edit before sharing)
.build/debug/slashcommand apply 2 --orca <handle> --agent claude --trace # name the target yourself
SLASHCOMMAND_CONFIG=/path/presets.json .build/debug/slashcommand list    # use another presets file
SLASHCOMMAND_SCREEN_LAG_MS=520 .build/debug/slashcommand apply 1 --orca <handle> --agent claude   # take the Ghostty path in another terminal
```

### CLI exit codes

When `slashcommand apply`, `effort`, or `doctor` stops without switching, it prints `<disposition> <reason>` on the first line of stderr (or `reason` in `doctor`) and exits with a code that distinguishes whether keys were sent:

| Exit code | Disposition | Meaning |
|---|---|---|
| `0` | `switched` / `switchedWithWarning` | Switch completed (`doctor`: ready to switch) |
| `2` | `nothingToDo` | Preset has no entry for this agent, or no change was needed |
| `3` | `awaitingUser` | The agent asked a question (for example a confirmation prompt); answer it in the terminal |
| `10` | `nothingSent` | Stopped before sending any key (no keys were sent) |
| `11` | `backedOut` | Sent keys, then closed any picker/dialog and confirmed the input box is back |
| `12` | `stoppedMidway` | Stopped after sending keys without confirming clean recovery — check the terminal |
| `1` | — | Usage error or other unexpected error |

### Rules for testing against real agents

These exist because each of them has gone wrong once.

- **Use a separate test session.** Never send test input to a session doing real work.
- **Read the screen before sending anything** to the test session.
- **Copy each agent's defaults file before the test and compare it afterwards.** A hash alone cannot tell you what changed. The files: `~/.claude/settings.json`, `~/.codex/config.toml`, `~/.grok/config.toml`, `~/.gemini/antigravity-cli/settings.json`, `~/.local/state/opencode/model.json`.
- **If a file differs, restore only the key your test changed.** Other sessions write these files too, and so does the user.
- **Write the target on the command line literally.** In zsh, `$T` holding `--orca <handle> --agent claude` is passed as one argument. The command refuses it (`unknown option: --orca <handle> --agent claude`) and sends nothing, as it refuses an empty `"$T"` or a target value without its option; an unquoted `$T` that is empty passes nothing at all, and the command then addresses the frontmost session.
- A target named on the command line skips detection. Check detection separately with `where` and `doctor`.
- A low window for testing: `tmux -L sctest new-session -d -s sctest -x 90 -y 14 claude`, then `--tmux sctest:0.0 --tmux-socket sctest --agent claude` (`--tmux` needs `--agent`). It touches neither the screen nor the focus. Finish with `tmux -L sctest kill-server`.

### Seeing the interface without Screen Recording permission

```sh
SlashCommandApp --snapshot out.png [--dark] [--collapsed] [--height N]   # the Settings window as an image
SlashCommandApp --menu-text [bundle id]                                  # the menu as text, as if that app were in front
SlashCommandApp --report-url                                             # the address Report a Problem… opens, without opening it
```

Prefix `SLASHCOMMAND_L10N_DIR=$PWD/Resources SLASHCOMMAND_LANG=ko` to see another language.

To ask the installed app, not your terminal, about its own Automation permission:

```sh
open -n -W -a "Slash Command" --stdout /tmp/status.txt --args --automation-status com.mitchellh.ghostty
# 0 allowed · -1743 denied · -1744 not asked yet
```

## Adding support for a new agent version

1. Run `slashcommand doctor --screen` in a session of that version.
2. Follow the checking steps in [CONTRACT.md](CONTRACT.md#4-checking-a-new-version-or-a-new-terminal).
3. If the screen wording changed, add a screen sample to the tests first, then change the reader.
4. Add the version to the driver's `testedVersions` in `Sources/SlashCommandCore/AgentDriver.swift` (which feeds `AgentVersions.tested`) and to [Agents](agents.md#versions). `AgentRegistryTests` checks that the two lists match.

## Adding a new agent

Agents are registered in one place: `Agents.all` in `Sources/SlashCommandCore/AgentDriver.swift`.

1. Add the enum case to `Agent` in `Sources/SlashCommandCore/Config.swift` (and its preset field if needed).
2. Implement an `AgentDriver` type (its `agent`, `displayName`, `AgentGrammar`, process `matches`, `inputVisible`, `apply`, `stepEffort`, `summarize`, `launch`, and `testedVersions`) and route all key writes through `GuardedIO`.
3. Add one line to `Agents.all` in `Sources/SlashCommandCore/AgentDriver.swift`. Refusal messages use `Agents.displayList` automatically.
4. Add at least one `input` screen fixture to `Tests/SlashCommandCoreTests/Fixtures/manifest.json`, add a fake + sweep case in `Tests/SlashCommandCoreTests/Sim/`, and document the tested versions in [Agents](agents.md#versions).
5. Run `swift test` — `AgentRegistryTests`, `FixtureMatrixTests`, `GuardedIOTests`, and `SweepTests` verify the 1:1 registry invariant, fixtures, safety gate, and version table.

## Languages

English is the base. The English sentence in the code is the key: `loc("Quit Slash Command")`. Translations are in `Resources/<language>.lproj/Localizable.strings`, and `build-app.sh` copies them into the app bundle. macOS picks among the languages the bundle contains, following the user's language order.

- Placeholders are `%@` (in order) and `%1$@` (numbered, for languages with a different word order).
- A test checks every language against the sentences in the code and compares the placeholders. Change or add a sentence and the test fails until every translation is updated.
- Not translated: the agents' own screen text (`Select model`), product names, the command line tool's own output, and the labels in the log file.
- To add a language, add `Resources/<language>.lproj/` with `Localizable.strings` and `InfoPlist.strings` (the text macOS shows when it asks for Automation).
- Most existing tests run with the Korean table switched on (`KoreanMessagesTestCase`), so the Korean sentences they assert have gone through the whole path: English sentence, translation, values filled in.

Code comments are mostly in Korean for now. New comments in English are welcome.

## Icons

The icon is a key with a slash on it. `swift scripts/make-icon.swift` regenerates `scripts/AppIcon.icns` (`--preview file.png [size]` writes a single image). The menu bar icon is drawn from the same shape as a template image in `StatusIcon.swift`.

## Signing

`build-app.sh` signs with an "Apple Development" certificate when one is in the keychain, and ad-hoc otherwise. With an ad-hoc signature macOS asks for the permissions again after every build, because the app's identity changes. A certificate-signed build uses the Hardened Runtime with one entitlement, `com.apple.security.automation.apple-events`, which the AppleScript connections to Ghostty and iTerm2 need.

## Releasing

Releases are built on a maintainer's Mac. The macOS CI only builds and tests; it does not sign, notarize or package.

```sh
./scripts/release.sh                # universal build, Developer ID signature, notarization, stapling → dist/Slash-Command.dmg and .zip
./scripts/release.sh --no-notarize  # stop after signing
```

The script needs a "Developer ID Application" certificate and a `notarytool` keychain profile named `slashcommand-notary` (`xcrun notarytool store-credentials slashcommand-notary`). It refuses to run when `CHANGELOG.md` has no section for the version in `scripts/Info.plist`. Run it in a login session; over ssh the keychain is locked and `codesign` fails.

Tag the commit used for the macOS build. The version comes from the same plist as the build script.

```sh
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' scripts/Info.plist)
tag="v$version"
git tag "$tag" && git push origin "$tag"
```

The tag starts the [Windows release workflow](../.github/workflows/windows-release.yml). It checks the pinned Swift installer's SHA-256, verifies the tag against `WindowsAppModel.swift`, runs the tests and packages the Windows build. Wait for the workflow to finish. It creates a draft release and attaches `Slash-Command-Windows-x64.zip` and its `.sha256` file.

If the workflow stopped before attaching the Windows files, check for its draft with `gh release view "$tag"`. If GitHub reports that the release does not exist, create a draft for the pushed tag.

```sh
gh release create "$tag" --draft --verify-tag --title "Slash Command $version" --notes-file notes.md
```

If the Windows files are missing, rerun the failed workflow or use the manual Windows build described below to attach the tested zip and checksum.

In the same shell on the Mac, upload the macOS files to the draft and set its notes.

```sh
gh release upload "$tag" dist/Slash-Command.dmg dist/Slash-Command.zip
gh release edit "$tag" --title "Slash Command $version" --notes-file notes.md
gh release view "$tag" --json isDraft,assets --jq '{draft: .isDraft, files: [.assets[].name]}'
```

Confirm the release is a draft with `Slash-Command.dmg`, `Slash-Command.zip`, `Slash-Command-Windows-x64.zip` and `Slash-Command-Windows-x64.zip.sha256` attached. The README download links use these asset names, and Homebrew installs the macOS zip. Publish the verified draft with `gh release edit "$tag" --draft=false`.

A manual Windows workflow run (`gh workflow run windows-release.yml`) keeps its output as a workflow artifact. For a manual build on a Windows PC, follow [Windows](#windows) using the same tagged source and attach the zip and checksum to the draft for that tag.

Then update the Homebrew cask in [yohangwak/homebrew-tap](https://github.com/yohangwak/homebrew-tap): set `version` and the zip's `sha256` that `release.sh` printed in `Casks/slash-command.rb`, and check it before pushing (on Homebrew 7+, trust the tap once first if `brew` flags it as untrusted):

```sh
brew trust yohangwak/tap
brew style yohangwak/tap
brew audit --cask --online --strict yohangwak/tap/slash-command
```
