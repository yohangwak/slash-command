# Slash Command

**대화를 끊지 않고, 단축키 한 번으로 코딩 에이전트의 모델과 effort 를 바꿉니다.**

[English](README.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [Español](README.es.md)

**[macOS 용 내려받기](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command.dmg)** · macOS 13 이상 · Apple 실리콘과 Intel  
**[Windows 용 내려받기](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command-Windows-x64.zip)** · Windows 11 · x64

![단축키를 누를 때마다 Claude Code 가 Sonnet, Fable, Opus 로 바뀌고 effort 가 올라가며, 바뀔 때마다 알림이 뜹니다](docs/assets/demo.gif)

Slash Command 는 macOS 메뉴 막대 앱이자 Windows 트레이 앱입니다. 터미널에서 **⌥⌘1 … ⌥⌘9**(Windows 에서는 **Shift+Alt+1 … 9**) 를 누르면 맨 앞 세션의 에이전트가 그 번호 프리셋의 **모델 + effort** 로 바뀝니다. **⌥⌘=** 와 **⌥⌘-** 는 effort 만 한 단계 올리고 내립니다.

**Claude Code, Codex, Grok, Antigravity, OpenCode** 를 macOS 에서는 **Ghostty, Orca, iTerm2, WezTerm, kitty**, Windows 에서는 **Windows Terminal, WezTerm, Orca(1.4.254 이하)** 에서 지원합니다.
macOS 에서는 **Orca 채팅 UI** 와 **T3 Code 채팅 UI** 에서도 다섯 에이전트(Claude Code, Codex, Grok, Antigravity, OpenCode)를 모두 지원합니다.

- **키 한 번.** `/model` 을 치고, 행을 찾고, effort 를 맞추는 일을 대신합니다.
- **대화 도중에도 됩니다.** 쓰던 글은 입력창에 그대로 남습니다.
- **이 세션만 바꿉니다.** 새 세션의 기본값은 그대로입니다. (OpenCode 2.4 는 모델마다 effort 를 하나씩 저장하고 실행 중인 세션에도 적용하므로, 거기서는 고른 effort 가 그 모델에 저장된 채 남습니다. [Agents](docs/agents.md#notes-per-agent) 참고.)
- **번호 하나로 모든 에이전트.** 1번이 Claude Code 에서는 Opus, Codex 에서는 GPT 모델일 수 있습니다. 앱이 맨 앞의 에이전트가 무엇인지 봅니다.
- **조심스럽게 설계했습니다.** 에이전트의 입력창이 보일 때만 키를 보내고, 확실하지 않으면 멈춥니다.

## 설치

### macOS

macOS 13 이상이 필요합니다.

1. [**Slash-Command.dmg**](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command.dmg) 를 내려받습니다.
2. 파일을 열고 **Slash Command** 를 **Applications**(응용 프로그램) 폴더로 끌어다 놓습니다.
3. 응용 프로그램 폴더에서 Slash Command 를 엽니다. 메뉴 막대에 `/` 키 모양 아이콘이 생깁니다.
4. 그 아이콘에서 **설정…** 을 열고 맨 위의 **권한** 칸을 씁니다. 버튼이 시스템 설정의 해당 화면을 바로 열어 줍니다.

**Homebrew** 를 쓰면 1·2단계 대신 이렇게 설치합니다.

```sh
brew install --cask yohangwak/tap/slash-command
```

이렇게 설치하면 명령줄 도구도 `slashcommand` 로 링크됩니다.

4단계의 권한은 이런 데 씁니다.

| 권한 | 쓰는 곳 |
|---|---|
| **손쉬운 사용** (macOS 27 에서는 *기기 제어 및 데이터 접근* 목록) | Ghostty 화면 읽기, Orca 에서 화면에 보이는 탭 알기, T3 Code 채팅 전환, iTerm2 의 입력 방송(Broadcast Input)이 꺼져 있는지 확인 |
| **자동화** (Slash Command → Ghostty, Slash Command → iTerm2) | 터미널에 글자 넣기. 그 터미널에서 단축키를 처음 누를 때 macOS 가 묻습니다 |

WezTerm 과 kitty 는 둘 다 필요 없고, Orca 와 T3 Code 는 손쉬운 사용만 필요합니다. kitty 는 원격 제어를 켜야 합니다. 자세한 것은 [Terminals](docs/terminals.md)를 보세요.

로그인할 때 자동으로 띄우려면 설정의 **일반** 에서 **로그인할 때 실행** 을 켭니다.

<details>
<summary>소스에서 빌드하기</summary>

```sh
git clone https://github.com/yohangwak/slash-command.git
cd slash-command
./scripts/build-app.sh --install   # 빌드해서 ~/Applications 에 복사하고, ~/.local/bin 폴더가 있으면 slashcommand 링크를 겁니다
```

Swift 도구(Xcode 또는 Command Line Tools)가 필요합니다. 서명 인증서가 없으면 임시 서명이 되어, 다시 빌드할 때마다 macOS 가 권한을 다시 묻습니다.

</details>

### Windows

x64 Windows 11 이 필요합니다.

1. [**Slash-Command-Windows-x64.zip**](https://github.com/yohangwak/slash-command/releases/latest/download/Slash-Command-Windows-x64.zip) 을 내려받습니다.
2. 파일을 오른쪽 클릭해 **압축 풀기…** 를 고르고, 계속 둘 폴더(예: `%LOCALAPPDATA%\Programs`)에 풉니다.
3. 풀린 **Slash Command** 폴더의 **Slash Command.exe** 를 엽니다. 알림 영역에 `/` 키 아이콘이 생깁니다. **^** 화살표 안에 숨어 있을 수 있습니다.
4. 로그인할 때 켜지게 하려면 아이콘을 눌러 **로그인할 때 실행** 를 고릅니다.

Windows 앱은 아직 코드 서명이 없어서, 처음 열 때 SmartScreen 이 «Windows의 PC 보호» 를 띄울 수 있습니다. **추가 정보** → **실행** 을 고르세요. 릴리스마다 zip 의 SHA-256 을 `Slash-Command-Windows-x64.zip.sha256` 에 적어 둡니다.

권한은 필요 없습니다. 명령줄 도구 `slashcommand.exe` 는 같은 폴더에 있습니다.

## 쓰기

| 키 | 하는 일 |
|---|---|
| `⌥⌘1` … `⌥⌘9` | 맨 앞 에이전트를 그 프리셋의 모델과 effort 로 바꿉니다 |
| `⌥⌘=` / `⌥⌘-` | 모델은 그대로 두고 effort 를 한 단계 올리거나 내립니다 |

새 모델은 에이전트 화면에 나옵니다. 화면 아래 작은 알림은 전환이 거부되거나 실패했을 때, 답을 기다릴 때, 경고가 있을 때 뜹니다. 전환할 때마다 에이전트가 답한 결과(예: `Opus 5.6 · high`)도 보려면 설정에서 **전환할 때마다 알림 보이기**를 켜세요(Windows 는 트레이 메뉴 **프리셋 파일 열기**로 연 파일에 `"successNotice": true`). 단축키는 지원하는 터미널이 맨 앞일 때만 잡으므로, 다른 앱에서는 같은 키가 원래대로 동작합니다. 설정에서 기본 수정자 키를 바꾸거나 각 프리셋·effort 단축키 배지를 클릭해 원하는 키 조합으로 직접 변경할 수 있습니다.

메뉴 막대 아이콘을 누르면 맨 앞 세션의 에이전트와, 각 프리셋이 그 에이전트에 무엇을 하는지 보입니다.

**Windows 에서는** 키가 **Shift+Alt+1 … 9**, **Shift+Alt+=**, **Shift+Alt+-** 이고, 트레이 아이콘 메뉴에 같은 내용이 보입니다. Windows Terminal 에서는 Shift+Alt+= 와 Shift+Alt+- 가 «창 복제(Duplicate pane)» 키이기도 한데, Windows Terminal 이 맨 앞인 동안에는 Slash Command 가 가져갑니다. Windows Terminal 에 남겨 두려면 프리셋 파일에서 `"effortKeys": false` 로 두거나 `modifiers` 를 바꾸세요.

## 프리셋

**설정… → 프리셋** 에서 편집하거나 `~/.config/slashcommand/presets.json` 을 직접 고칩니다. Windows 에서는 `%USERPROFILE%\.config\slashcommand\presets.json` 이고, 트레이 메뉴의 **프리셋 파일 열기** 로 엽니다. Windows 에는 아직 설정 창이 없습니다.

```json
{
  "version": 1,
  "slots": [
    { "claude": { "model": "opus",   "effort": "high" }, "codex": { "model": "gpt-6.3-astra", "effort": "high" } },
    { "claude": { "model": "sonnet", "effort": "high" }, "codex": { "model": "gpt-6.2-sol", "effort": "high" } },
    { "name": "밤샘", "claude": { "model": "fable", "effort": "max" } }
  ]
}
```

프리셋 번호는 «의도» 입니다. 프리셋마다 에이전트별 설정을 하나씩 두고, 단축키는 맨 앞 에이전트의 설정을 씁니다. 그 에이전트의 설정이 없는 프리셋은 거기서 아무것도 하지 않습니다. 모든 키는 [Presets](docs/presets.md)에 있습니다.

## 명령줄

앱에는 같은 전환 로직을 쓰는 명령줄 도구가 들어 있습니다. Homebrew 로 설치했다면 `slashcommand` 로 바로 부를 수 있습니다. 디스크 이미지로 설치했다면 도구가 앱 묶음 안에 있으므로 한 번 링크를 겁니다.

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf "/Applications/Slash Command.app/Contents/MacOS/slashcommand-cli" /usr/local/bin/slashcommand
```

Windows 에서는 `slashcommand.exe` 가 `Slash Command.exe` 옆에 있습니다. 그 폴더를 `PATH` 에 넣으면 `slashcommand` 로 부를 수 있습니다.

그다음:

```sh
slashcommand list              # 프리셋 목록
slashcommand where             # 맨 앞 터미널과 그 에이전트
slashcommand doctor --screen   # 대상·화면 읽기·입력창 점검. 아무것도 보내지 않습니다
slashcommand apply 2 --trace   # 프리셋 2 를 적용하고 단계별 시간을 찍습니다
slashcommand run 2 claude      # 프리셋 2 로 새 세션을 엽니다
```

## 지원 범위

| 터미널 | 참고 |
|---|---|
| Ghostty | 손쉬운 사용과 자동화가 필요합니다. Ghostty 안의 tmux 는 Ghostty 1.4 가 필요합니다 |
| Orca | 손쉬운 사용(화면에 보이는 탭을 알기 위해). 사이드바를 켜 두세요 |
| T3 Code | 채팅 UI 전용. 손쉬운 사용만 필요(키 입력 없음). 내장 터미널 서랍은 미지원 |
| iTerm2 | 자동화가 필요하고, 입력 방송 확인에 손쉬운 사용이 필요합니다 |
| WezTerm | 설정할 것 없음 |
| kitty | 먼저 원격 제어를 켭니다 |
| tmux | Orca, iTerm2, WezTerm, kitty, Ghostty 1.4 안에서 |

Terminal.app 과 VS Code 터미널은 지원하지 않습니다.

Windows:

| 터미널 | 참고 |
|---|---|
| Windows Terminal | 설정할 것 없음. Windows Terminal 밖에서 열어 넘겨받은 칸(시작 메뉴에서 연 셸을 Windows 가 Windows Terminal 에 넘긴 경우)은 지원하지 않습니다 |
| Orca | 설정할 것 없음. Orca 1.4.254 이하만 지원합니다(1.4.255 이상에서는 Orca 가 기존 상태 행을 갱신하지 않아 Windows 에서 전송을 거부합니다) |
| WezTerm | 설정할 것 없음. WSL·tmux·SSH 를 돌리는 칸은 지원하지 않습니다. Grok, Antigravity, OpenCode 는 `keepDefaults` 를 꺼야 전환합니다 |

Windows 에서는 관리자 권한으로 띄운 창, WSL, tmux, Warp, VS Code 터미널을 지원하지 않습니다. Windows 에서 OpenCode 는 `keepDefaults` 를 꺼야 전환합니다.

Slash Command 는 화면을 읽으며 각 에이전트의 모델 선택창을 조작하므로, 그 선택창에 보이는 글에 기댑니다. 에이전트가 그 글을 바꾸면 전환은 멈추고 더는 아무것도 보내지 않습니다. 쓰는 버전이 확인되지 않은 것이면 `slashcommand doctor` 가 알려 줍니다. 지금까지 확인한 버전은 [에이전트](docs/agents.md#versions) 문서에 있습니다.

## 개인정보

Slash Command 는 시작할 때나 백그라운드에서 네트워크 연결을 열지 않습니다. 터미널 화면은 무엇을 보낼지 정할 때만 읽습니다. 기록 파일(macOS `~/Library/Logs/SlashCommand/slashcommand.log`, Windows `%LOCALAPPDATA%\SlashCommand\Logs\slashcommand.log`)에는 누른 키, 결과, 걸린 시간이 남습니다. 화면에 있던 글은 남기지 않습니다. 설정이나 메뉴의 「문제 보고…」는 버전 번호(Slash Command·시스템·에이전트)를 채운 GitHub 이슈 양식을 브라우저에서 엽니다. 이 번호는 페이지가 열릴 때 주소에 담겨 GitHub에 전달되고, 이슈는 제출해야 올라갑니다. 사용자가 직접 누를 때에 한해 두 동작만 네트워크를 씁니다. 설정의 **Antigravity 모델 새로 고침**은 이 맥에서 `agy models` 를 실행해 이미 로그인된 계정으로 모델 목록을 읽고(프롬프트는 보내지 않음), **업데이트 확인…**은 쿠키나 사용자 데이터 없이 GitHub 공개 최신 릴리스 API(`api.github.com/repos/yohangwak/slash-command/releases/latest`)에 GET 요청을 한 번 보내며 사용자가 선택할 때만 릴리스 페이지를 엽니다.

## 문서

아래 문서는 영어로만 있습니다.

- [Presets](docs/presets.md): 프리셋 파일, `run` 으로 새 세션 열기
- [Terminals](docs/terminals.md): 터미널별 설정과 한계, tmux
- [Agents](docs/agents.md): 에이전트마다 어떻게 바꾸는지, 기본값은 어떻게 되는지
- [How it works](docs/how-it-works.md): 대상 찾기, 선택창, 확인 창, 걸리는 시간
- [Safety and limits](docs/safety.md): 키를 보내기 전에 앱이 지키는 규칙
- [Development](docs/development.md): 빌드, 테스트, 언어 추가

## 언어

앱은 시스템 언어를 따릅니다. 영어, 한국어, 일본어, 중국어(간체), 스페인어, 프랑스어, 독일어, 포르투갈어, 아랍어가 들어 있습니다. 영어와 한국어 말고는 기계 번역이며, 고쳐 주시면 반영합니다.

## 기여

버그 제보, 새 에이전트 버전에 맞춘 수정, 번역 교정을 환영합니다. [CONTRIBUTING.md](CONTRIBUTING.md)를 보세요.

## 라이선스

[MIT](LICENSE)

Slash Command 는 독립 프로젝트입니다. Anthropic, OpenAI, xAI, Google, OpenCode, 그리고 지원하는 터미널의 제작사와 관계가 없습니다. 제품 이름은 호환성을 설명하는 데에만 썼습니다.
