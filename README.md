# UsageBar

macOS 메뉴바에 Claude Code와 Codex의 플랜 한도 사용률(5시간, 주간)을 막대그래프로 보여주는 앱입니다.

Anthropic이나 OpenAI가 만든 앱이 아닌 비공식 도구입니다. 두 도구가 내 Mac에 남기는 파일의 형식에 기대고 있어서, 업데이트로 형식이 바뀌면 동작하지 않을 수 있습니다.

## 화면

- 메뉴바: 도구마다 글자(C는 Claude Code, X는 Codex), 굵은 막대(5시간 한도), 그 아래 얇은 막대(주간 한도), 5시간 사용률을 표시합니다.
- 클릭하면 여는 창:
  - 도구별 5시간, 주간 사용률과 리셋까지 남은 시간
  - 최근 7일 일별 토큰 막대 차트(입력과 출력, 캐시 읽기 제외)
  - 메뉴바에 표시할 도구 선택, 로그인 시 실행

설치되지 않은 도구(`~/.claude`나 `~/.codex` 폴더가 없는 경우)는 표시하지 않습니다.

## 동작 방식

UsageBar는 로컬 파일만 읽습니다. 네트워크 요청을 보내지 않고, 로그인 정보나 API 키를 읽지 않습니다.

| 항목 | 읽는 파일 | 갱신 시점 |
|---|---|---|
| Claude Code 한도 | `~/.claude/usagebar/rate_limits.json` (아래 상태줄 스크립트가 저장) | Claude Code를 쓰는 동안 |
| Codex 한도 | `~/.codex/sessions/**/*.jsonl` | Codex를 쓸 때마다 |
| 일별 토큰 | `~/.claude/projects/**/*.jsonl`, `~/.codex/sessions/**/*.jsonl` | 1분마다 다시 읽음 |

대화 기록에서는 토큰 수와 한도 값만 꺼내 쓰고, 대화 내용은 저장하거나 밖으로 보내지 않습니다.

한도 값은 이 Mac에서 마지막으로 해당 도구를 쓴 시점 기준입니다. 웹이나 다른 기기에서 쓴 양은 이 Mac에서 다시 쓸 때 반영됩니다. 리셋 시각이 지나면 0%로 표시합니다.

## 요구 사항

- macOS 14 이상
- Swift 툴체인 (Xcode 또는 Command Line Tools)
- `/usr/bin/jq` (Claude 상태줄 스크립트가 사용)
- 구독 계정 로그인: Claude Code는 Pro나 Max, Codex는 ChatGPT 계정. API 키로 쓰는 경우에는 플랜 한도가 없어서 사용률이 표시되지 않습니다.

## 빌드와 설치

```sh
./build.sh
mv build/UsageBar.app /Applications/
open /Applications/UsageBar.app
```

`build.sh`는 `swift build -c release`로 빌드한 뒤 `build/UsageBar.app` 번들을 만들고 ad-hoc 서명을 합니다. 직접 빌드하지 않고 다른 곳에서 받은 앱은 처음 실행할 때 macOS가 막을 수 있습니다. 이때는 시스템 설정의 개인정보 보호 및 보안에서 허용하세요.

## Claude Code 한도 설정

Claude Code는 플랜 한도 사용률을 로컬 파일에 남기지 않고, 상태줄(statusline) 명령에만 넘겨줍니다. `scripts/statusline.sh`는 이 값을 `~/.claude/usagebar/rate_limits.json`에 저장하고, 상태줄에 모델과 사용률을 한 줄로 출력합니다.

```sh
mkdir -p ~/.claude/usagebar
install -m 755 scripts/statusline.sh ~/.claude/usagebar/statusline.sh
```

`~/.claude/settings.json`에 다음을 추가합니다.

```json
"statusLine": {
  "type": "command",
  "command": "~/.claude/usagebar/statusline.sh"
}
```

설정 후 Claude Code에서 메시지를 한 번 보내면 파일이 생기고 UsageBar에 표시됩니다.

이미 다른 상태줄을 쓰고 있다면, 그 스크립트가 받은 입력을 이 스크립트에도 넘기도록 합쳐야 합니다. 예를 들어 기존 스크립트 안에서 입력을 변수에 받은 뒤 `printf '%s' "$input" | ~/.claude/usagebar/statusline.sh >/dev/null`을 실행하면 됩니다.

## Codex 한도 설정

따로 설정할 것이 없습니다. Codex는 대화할 때마다 한도 사용률을 세션 기록에 남깁니다.

## 개발용 옵션

- `UsageBar --snapshot <폴더>`: 창과 메뉴바 그림을 PNG로 저장하고 종료합니다.
- `USAGEBAR_HOME=<폴더>`: 홈 폴더 대신 지정한 폴더에서 기록을 읽습니다. 한 도구만 설치된 경우 등을 시험할 때 씁니다.

Command Line Tools에는 SwiftUI의 `@State` 매크로 플러그인이 없어서, 코드에서는 `State`를 타입으로 직접 씁니다.

## 라이선스

MIT
