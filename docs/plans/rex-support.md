# rex-support

- 절차 정본: drive-agent-loop 스킬. 컴팩션이나 세션 교체 뒤에는 스킬과 이 파일을 다시 읽는다.
- 대상: terminal-checkout · `app/` · `extension/` · 설치 및 문서
- 시작 커밋: `1ba5c48`
- 기준 트리: `/Users/choongjaelee/Codes/terminal-checkout/.claude/worktrees/rex-support-review` (`worktree-rex-support-review`) · 작업 트리: `/Users/choongjaelee/Codes/terminal-checkout-rex-support-work` (`rex-support-work`)
- 현재: R0 · 마지막 승격 없음 · 리뷰 중 없음 · 게이트 미실행 · 설계 리뷰 대기
- 최근 검증자 판정: 미요청 · 원문 없음

## 배경 — 확인한 원천

- [프로젝트 계약](../../CLAUDE.md) — TCC 프로세스 경계, 바이트 보존, claude 입력 게이트와 AppKit 검증 규칙을 정의한다.
- [새 터미널 체크리스트](../new-terminal-checklist.md) — Core·App·설치·문서·테스트 변경 지점과 실기기 검증을 정리한다.
- [cmux 통합](../context/cmux-integration.md) · [하위 프로세스 실행](../context/subprocess-execution.md) — 대상 고정, 재시도와 명령 길이 계약, 제한 시간과 파이프 처리의 근거를 기록한다.
- [claude 입력 전달](../context/claude-input-delivery.md) · [탭 활성화](../context/tab-activation.md) — 반영 판정과 정리, 전경 앱 및 선택된 탭을 보존하는 조건을 기록한다.
- [배치 fan-out](../context/batch-fan-out.md) · [테스트](../context/testing.md) — 전건 사전 검증, 행별 결과, 순수 로직과 실기기 검증의 경계를 기록한다.
- [설정 창](../context/setup-window-design.md) · [서명과 권한](../context/signing-and-permissions.md) · [현지화](../context/localization.md) — 설정 상태 표시의 의미, 권한 주체, 카탈로그 검증 계약을 기록한다.

## 목표

Rex를 General에서 선택하고 재시작 뒤에도 복원하며, 설치와 연결 상태를 확인할 수 있다. Rex만 설치된 환경에서도 설치 사전 점검을 통과한다.
GitHub 버튼과 Terminal Test는 확정된 로컬 세션에 새 탭을 열고, 전경 또는 배경 선택을 지키며 명령을 제출한다.
타이핑 경로의 claude 입력은 새 블록에 고정되어 배경 탭에서도 도달한다. 기존 단일 평문 시작 메시지 경로도 동작한다.
PR·이슈 목록의 배치는 각 행의 명령, 입력과 결과를 대응시킨다. README 4개, 확장 로케일 5개, 개발 규칙과 실기기 체크리스트에 확정 동작이 반영된다.

## 완료의 정의

- 반드시 재현해 막아야 끝인 실패 — 배경 실행이 키보드 포커스를 가져감, 원격·잘못된 세션이나 블록에 입력함, 멀티바이트 명령이 잘리거나 정규화됨, 화면 읽기 실패나 스크롤백 일치로 CR이 나감, PID 교체 뒤 잔여 입력이 제출됨, 생성 응답 유실이나 쓰기 실패 후 다시 보내 중복 실행함, 배치의 행과 결과가 엇갈림.
- 인수 판정 — 드라이버가 Swift·Node·로케일 게이트와 체크리스트를 실행한다. GUI 앱에서 선택 및 상태를 확인하고 Terminal Test·GitHub 버튼·확장 아이콘·배치를 실행한다. 탭과 실제 cwd, 전경 앱과 선택된 탭, 블록별 claude transcript, 앱 로그와 행별 결과를 대조한다. 쓰기 응답은 큐 수락을 증명하며, 실제 제출은 실기기에서 확인한다.
- 코퍼스 범위 — `docs/new-terminal-checklist.md` 의 PR·이슈·저장소와 두 목록, 타이핑을 예약하는 기본 프리셋 4개와 단일 평문 시작 메시지, 배치 N=1·25 및 혼합 결과, CR 포함 1023·1024·1025 UTF-8 바이트, NFC/NFD 쌍, 설치·서버·앱 상태 및 전경·배경 조합. 외부 코퍼스는 필요 없다.
- 원자성·부분 실패·롤백 경계 — 전건 검증 뒤 행별 실행·결과 계약을 유지한다. 탭 생성은 요청별 고유 키로 식별하며, 같은 생성 요청만 서버가 보장을 제공하는 범위에서 동일 키로 재시도할 수 있다. 응답이 불확실한 명령 쓰기와 claude CR은 재전송하지 않는다. 이미 생성된 탭이나 실행된 다른 행을 자동으로 되돌리지 않는다. 명령을 넘기기 전 실패는 기존 실패 응답으로, 타이핑 전달 중 실패는 기존 전달 로그와 정리 경로로 보고한다.

## 상정 행위자 — 누가 이 실패를 일으킬 수 있는가

- 사용자는 여러 Rex 창과 로컬·원격 세션을 오가거나 다른 앱에서 입력을 계속하고, 버튼을 연속으로 누르거나 탭을 닫을 수 있다.
- Chrome 서비스 워커와 확장 페이지는 기존 단일·배치 요청을 보낸다. 행별 입력과 사용자가 입력한 Unicode 텍스트가 앱으로 들어온다.
- 같은 uid의 Rex 서버·로컬 CLI 및 접속 클라이언트는 세션과 블록을 만들고 닫을 수 있다. 목록에는 로컬 GUI와 기타 클라이언트가 함께 나타날 수 있다. 드라이버 실측(2026-12-08).
- 셸·claude·macOS PTY는 초기화 중 canonical/raw 모드를 바꾸고, 화면에 같은 텍스트를 그리거나 스크롤하며, 블록이 살아 있어도 전경 PID가 교체될 수 있다.
- CLI 또는 서버가 늦게 응답하거나 종료·재시작할 수 있다. 생성·쓰기 수락과 응답 수신 사이에 실패할 수 있다.

## 비목표 — 건드리지 않는다

- 원격 호스트·iOS 세션을 명령 실행 대상으로 지원하는 기능, Rex 설정 파일 변경, 별도 권한 우회, 새 in-pane helper.
- 확장의 터미널 선택, Native Messaging 스키마·릴레이·manifest ID, 기존 프리셋이나 변수 검증 변경.
- 기존 터미널의 기본 선택과 배치 배치 방식 변경, cmux 워크스페이스 배치 기능을 Rex에 이식, Slack 핫키나 입력 정책 변경.

## 불변 원칙

- Chrome → relay → 소켓 → 앱 경계를 유지한다. LaunchServices로 실행되는 앱이 모든 실행을 소유한다. AppleScript 채택 시 `runAppleScript` 단일 stdin 경로를 쓴다.
- Rex 쪽으로 타이핑하는 명령 본문·claude 입력·Ctrl+U·Backspace·CR은 모두 `com.superlogical.terminal.write` 로 보낸다. 사용자 텍스트는 UTF-8 JSON stdin에 담고 정규화하지 않는다. argv에는 ASCII 메서드·ID·고정 옵션만 두고 환경변수에도 사용자 텍스트를 넣지 않는다. 모든 블록 호출에 세션 ID와 블록 ID를 명시한다. 바이트 수 응답은 큐에 들어간 길이로만 해석한다. 근거는 드라이버 실측(2026-12-08) 7·10이다.
- 명령과 CR의 UTF-8 합계가 1024바이트를 넘으면 raw 모드 확인 전까지 기다리고 기한이 지나면 쓰기 전에 실패한다. 기존 `cmuxCommandSendGate` 의 판정 규칙을 터미널 공통 함수로 일반화한다. cmux의 tty 탐색과 Rex의 블록 모드 관측은 각각 유지한다.
- `screenNeedsPaneProof` 는 false다. `submitClaudeInputs` 의 전경 claude·raw 모드·동일 PID 게이트, 매 입력의 마커 출현과 삭제 검증, 본문 반영 뒤 CR, 종료 정리를 재사용한다. 모든 타이핑 및 정리 바이트는 기존 `send(_:io:)` 의 동일 PID 확인을 거친다. 마커와 본문은 별개이며 CR을 시도한 입력은 다시 타이핑하지 않는다. 화면을 증명할 수 없으면 제출을 보류한다.
- 배경에서 Rex를 앞으로 가져오거나 사용자의 선택 탭을 바꾸지 않는다. 안전하게 배경 생성할 수 없는 상태는 생성 전에 실패로 표시한다. Rex 설정 파일은 앱에서 쓰지 않는다.
- 저장된 터미널 식별자와 폴백, 요청 검증, 배치 결과 순서, 전달 admission 수명 계약을 유지한다. 앱 설정과 상태 조회는 확장과 독립이다.
- 수정은 승인 뒤 시작한다. 회귀 테스트는 가능한 경우 기존 테스트 진입점에서 red→green을 확인한다. AppKit은 공유 `settle` 로 오프스크린에서 검증하고 창을 강제 레이아웃·표시·닫기 하지 않는다. Swift 테스트 게이트는 직렬 실행한다.
- 게이트 판정은 드라이버가 한다. 샌드박스 환경 실패는 결과 원문으로 보고한다. 계획 항목 번호·원장 식별자·루프 용어는 코드·주석·패키지 문서·커밋 본문에 넣지 않는다. 종결 시 계획 파일은 삭제한다. 작업 트리의 기존 변경은 보존하며 amend하지 않는다.

## 배치 점검 (0라운드)

모드: ultrafast

| 점검 | 결과 |
|:--|:--|
| 기준 트리의 worktree ignore | 드라이버 확인 대기 |
| `worktree.baseRef: "head"` 및 기준 HEAD 대조 | 드라이버 설정 확인 대기. 두 트리 HEAD `1ba5c48` |
| 에이전트 첫 보고 | `/Users/choongjaelee/Codes/terminal-checkout-rex-support-work` · `rex-support-work` · `1ba5c48` |
| 병렬 구현자와 계획 편집 담당 | 드라이버 배정 대기. 현재 초안 편집은 이 작업 트리의 구현자 |
| 리포 오버레이와 ignore | 드라이버 확인 대기 |
| cmux 패널 | 드라이버 신호 확인 대기 |
| 기준·작업 트리 의존성 동기화 | 드라이버 확인 대기 |
| git 밖 로컬 자산 env | 드라이버 확인 대기 |
| 증분 리뷰 첫 세 번의 소요 | 미실행 |

## 작업 항목

| # | 항목 | 부류 | 확정 결함 | 파일 집합 | 의존 | 상태 | 근거 | 승격 |
|:--|:--|:--|:--|:--|:--|:--|:--|:--|
| 1 | Rex CLI 탐색과 유한한 stdin RPC를 제공한다. 읽기 전용 연결 확인, API/블록 호출 형식, typed 결과·실패, 생성 ID 및 쓰기 바이트 수 검증을 고정한다. 기존 `runProcess(input:)` 를 사용한다. | CLI 전송 | — | 신규 `app/Sources/Core/RexControl.swift` · `app/Tests/CoreTests/RexControlTests.swift` | CLI 경로·기동 정책 결정 | todo | | |
| 2 | 기본 셸 블록을 `session.new_window` 로 생성하고 정확한 ID 쌍으로 명령과 CR을 쓴다. 세션 선택과 활성화 정책, 생성 복구와 공유 raw 게이트, 생성 전 확인할 실행·전달 전제 조건을 독립 실행 함수에 구현한다. | 탭 실행 | — | `app/Sources/Core/CmuxControl.swift` · 신규 `app/Sources/Core/RexLaunch.swift` · `app/Tests/CoreTests/CmuxTests.swift` · 신규 `app/Tests/CoreTests/RexLaunchTests.swift` | 1의 RPC·ID 계약, 3의 핸들 생성자, 세션·활성화·기동 결정 | todo | | |
| 3 | Rex 핸들에 CLI와 세션·블록을 고정한다. 블록 `process.child.pid` 에서 tty를 확인하고 기존 ps/stty 검사, 터미널 열 수, 블록 화면 읽기와 쓰기를 `ClaudeSessionIO` 에 연결한다. 화면 읽기와 잘린 응답에서의 제출 보류를 고정한다. | claude 전달 | — | `app/Sources/Core/ClaudeInjector.swift` · 신규 `app/Sources/Core/RexClaudeIO.swift` · `app/Tests/CoreTests/RexClaudeIOTests.swift` | 1의 RPC·ID 계약, 화면 행 결정 | todo | | |
| 4 | `Terminal.rex` 저장 식별자, 실행·`claudeInputBlocker` 분기와 모든 App의 exhaustive switch를 같은 승격에서 연결한다. 설정 자동 감지와 복원, General 팝업·Terminal Test·연결 상태, 공유 문제 영역과 프리뷰를 연결한다. 설치·GUI·서버·권한 상태를 확정 정책에 맞춰 구분하고, 조회가 앱이나 서버를 의도치 않게 시작하지 않게 한다. 기존 감지 순서 뒤에 Rex를 추가하는 초안이다. | 설정 및 상태 | — | `app/Sources/Core/{Terminal,TerminalRunner}.swift` · `app/Tests/CoreTests/CoreTests.swift` (`TerminalIdentifierTests`) · `app/Sources/App/{Settings,PermissionChecker,SetupWindowController,SetupWindowGeneralPane,SetupWindowSharedPanel,SetupWindowPreviewView,SetupWindowPresentation,Localization}.swift` · `app/Tests/AppTests/{SetupWindowTestSupport,SetupWindowPresentationTests,SetupWindowGeneralPaneTests,SetupWindowSharedPanelTests}.swift` · 신규 `app/Tests/AppTests/RexDetectionTests.swift` | 1의 감지·연결 계약, 2의 실행 함수와 오류, 5의 앱 문구 키 | todo | | |
| 5 | 앱의 5개 `Localizable.strings` 에 상태·안내·실행 실패 문구를 연결한다. AppleScript 채택 시 `NSAppleEventsUsageDescription` 본문과 5개 `InfoPlist.strings` 및 현재 권한 요청 흐름을 대조한다. | 앱 현지화 | — | `app/Sources/App/Resources/{en,ko,ja,zh-Hans,zh-Hant}.lproj/{Localizable,InfoPlist}.strings` · 필요 시 `app/Info.plist` · 신규 `app/Tests/AppTests/RexLocalizationTests.swift` | 세션·기동 정책 및 앱 문구 키 확정 | todo | | |
| 6 | PR·이슈 batch fan-out에서 행별 탭·admission·입력·결과 대응을 고정한다. 기본 후보는 기존 `runBatch == nil` 경로이며, 드라이버가 배치 전용 세션 고정을 선택할 때만 호스트 경로와 GitHub 프리뷰 해석을 바꾼다. | 배치 | — | `app/Tests/AppTests/HostProtocolTests.swift` · 필요 시 `app/Sources/App/{HostServer,SetupWindowGitHubPane}.swift` | 4의 통합 디스패치, 3의 전달 핸들, 배치 결정 | todo | | |
| 7 | Rex만 설치된 경우에도 설치 사전 점검을 통과시키고 전체 설치 후보 안내를 맞춘다. 설치 확인은 파일 시스템 검사로 수행한다. | 설치 사전 점검 | — | `install.sh` | CLI 경로·설치 조건 결정. 1과 동일한 후보 계약 | todo | | |
| 8 | 확장 설명 `extDescription` 의 지원 목록에 Rex를 추가하고 검토된 5개 카탈로그의 라이브 핀을 갱신한다. | 확장 현지화 | — | `extension/_locales/{en,ko,ja,zh_CN,zh_TW}/messages.json` · `tools/check-locales.js` 의 라이브 핀 | — | todo | | |
| 9 | 지원 표·설치·After running·Known limits·문제 해결의 Rex 안내를 4개 언어에 일치시킨다. | 사용자 문서 | — | `README.md` · `README.ko.md` · `README.ja.md` · `README.zh-Hant.md` | 세션·활성화·기동·배치 정책과 앱 표시 명칭 확정 | todo | | |
| 10 | 실측으로 선택한 Rex 경계와 기각 근거를 남긴다. 공통 탭 활성화 규칙의 Rex 적용은 기존 주제에 연결한다. | 설계 기록 | — | `CLAUDE.md` · `docs/context/{index,tab-activation}.md` · 신규 `docs/context/rex-integration.md` | 세션·활성화·기동·화면 행·배치 결정 | todo | | |
| 11 | 변경 지점과 실기기 체크를 업데이트한다. Rex 단독 설치, 상태 전환, 두 창과 원격/빈 current, cold/server-only, 전경·배경, 바이트 경계, 장시간 스크롤백과 교체된 claude, 배치 결과를 포함한다. | 실기기 체크리스트 | — | `docs/new-terminal-checklist.md` | 확정된 실행·전달·설정·배치 계약 | todo | | |

항목은 승인 후 하나씩 승격하며, 파일 집합과 계약이 독립인 갈래는 병렬로 배정할 수 있다. 정정은 기존 행 뒤에 개정 행으로 추가한다. 상태는 `todo → wip → claimed → verified → cleared → agreed` 로 진행하며 `verified` 이후와 `dropped` 판정은 드라이버가 맡는다. 근거에는 재실행 명령, 실행 건수와 결과를 적는다.

## 결정 원장

원장 행은 드라이버가 문구를 지정한 것만 적는다. 구현자가 발의한 사항은 「열린 질문」에 적는다.

| # | 유형 | 주장/위험 | 결정 | 근거 (명령·수치·경로 · SHA 또는 리뷰 번호) | 잔여 불확실성 |
|:--|:--|:--|:--|:--|:--|
| D1 | 드라이버 | 키 이벤트가 kitty 모드에서 Ctrl+U를 바꾸고 paste가 감싸며 argv·환경변수가 Unicode를 바꿀 수 있다 | write 전용, 사용자 텍스트는 JSON stdin, 블록에는 세션 ID도 명시 | 드라이버 실측(2026-12-08) 7·10 · `CLAUDE.md:85` | 부분 쓰기·응답 유실 형식 및 관측 |
| D2 | 드라이버 | 배경 전달의 입력 대상과 반영을 증명해야 한다 | ID로 화면을 읽고 `screenNeedsPaneProof=false`. 기존 입력 게이트·마커·정리를 재사용 | 드라이버 실측(2026-12-08) 7∼10 · `app/Sources/Core/ClaudeInjector.swift` | 현재 화면의 경계 |
| D3 | 드라이버 | canonical 버퍼에서 긴 명령과 CR이 잘릴 수 있다 | cmux와 같은 1024바이트 계약을 적용 | 드라이버 실측(2026-12-08) 8·9 · `app/Sources/Core/CmuxControl.swift:226` | Rex 새 블록의 관측 타이밍 |
| D4 | 드라이버 | 앱의 소유 범위를 Rex 설정까지 넓힐 수 있다 | 앱은 Rex 설정 파일을 쓰지 않는다 | 사용자 지시 · 드라이버 실측(2026-12-08) 2·5 | 선택 경로에 따라 Remote Control을 사용자 안내에 포함할지 결정 |
| D5 | 사용자 | 서버 API의 `session.new_window` focus:true는 서버 쪽 active window만 바꾸고 Rex.app 화면은 그 탭을 띄우지 않을 수 있다 | Rex.app이 새 탭을 보여 주는 제어 경로는 Rex 설정 General의 **Remote Control** 이다. macOS 자동화 권한(AppleScript)은 쓰지 않는다 | 사용자 결정(2026-12-08, R0 보고 회신) · 드라이버 실측(2026-12-08): 사용자 세션에 focus:true로 만든 탭의 블록이 10초 동안 owner null·desired [] (80x24) — 표시 중인 사용자 블록은 owner가 Mac 앱이고 desired 306x91. Remote Control이 꺼져 있으면 클라이언트 액션은 403 refused | Remote Control로 새 탭을 보여 주는 액션과 대상 창(세션) 선택은 드라이버 측정 전 |

## 전수 소탕 표

| 대상 | 판정 | 코드로 알 수 없는 이유 또는 `파일:행` |
|:--|:--|:--|
| 저장값·터미널 디스패치·전달 거부 | 변경 4 | `app/Sources/Core/Terminal.swift:17` · `app/Sources/Core/TerminalRunner.swift:105` · `app/Sources/Core/TerminalRunner.swift:332` |
| cli/stdin·AppleScript | 변경 1·2, 기존 실행 헬퍼 재사용 | `app/Sources/Core/TerminalRunner.swift:191` · `app/Sources/Core/AppleScriptSupport.swift:6` |
| 핸들·tty·sendKeys·screenText·해제 | 변경 3, Warp helper 수명 경로는 기존대로 | `app/Sources/Core/ClaudeInjector.swift:11` · `app/Sources/Core/ClaudeInjector.swift:1102` |
| ClaudeInputPlan·Request 단건·Native Messaging | 기존 경로 재사용 | 단일 평문은 claude 시작 인자로 렌더링되며 렌더된 셸 명령은 Rex CLI stdin으로 간다. |
| Request 검증·HostServer·CmuxGroupedExecution | 6에서 비-cmux 분기 검증 | `app/Sources/Core/Request.swift:314` · `app/Sources/App/HostServer.swift:233` |
| 설정 복원·탐지·권한·상태 | 변경 4·5 | `app/Sources/App/PermissionChecker.swift:23` · `app/Sources/App/SetupWindowController.swift:746` |
| General·공유 문제·프리뷰·연결 팝오버·GitHub 배치 | 변경 4·6 | `app/Sources/App/SetupWindowGeneralPane.swift:564` · `app/Sources/App/SetupWindowSharedPanel.swift:410` · `app/Sources/App/SetupWindowPresentation.swift:510` |
| 인스톨러·README·개발 근거·실기기 체크 | 변경 7·9·10·11 | `install.sh:35` · `docs/new-terminal-checklist.md` |
| 확장 5개 카탈로그·검수 핀 | 변경 8 | `extension/_locales/en/messages.json:6` · `tools/check-locales.js:28` · `tests/i18n.test.js:801` |
| `ext_field_claudeInputs_hint` · manifest · Slack 핫키 | 기존 계약 유지 | 입력 힌트의 권한 문장은 Warp 전용이다. manifest는 `extDescription` 키를 참조하고, Slack은 자체 argv 계획 뒤 공통 터미널 실행 경로를 쓴다. |

## 라운드 로그

### R0

#### 설계 리뷰 — 미요청

- 반박: 대기
- 처리: 대기
- 실측: 샌드박스 기준선. `swift build --build-tests --disable-sandbox` 종료 0 · `Build complete! (13.40초)`. `node --test` 종료 0 · `ℹ tests 427`. 빌드 경로 및 원문은 작업 트리의 `.git/tc-*` · `.git/rex-plan-swift.log` · `.git/rex-plan-node.log`. 드라이버 게이트는 미실행.
- 판정: 대기

## 열린 질문

- 세션 선택(2·4) — 드라이버 실측 필요. (a) AppleScript `current session` 은 마지막 사용 창의 세션을 직접 묻는 후보로, Rex 자동화 승인과 권한 상태 UI·AppleScript 출력 파서가 추가된다. `remote` 와 missing을 실제로 반환하는지, 포커스를 바꾸지 않는지 확인한다. (b) Mac app/macos/peer 클라이언트의 `session_ids` 는 TCC 및 사용자 설정 비용이 없고 CLI 조회만 추가되지만, 멀티윈도에서 유일성이나 앞 창을 보장하지 않는다. 유일한 로컬 후보만 허용할 경우 정확한 선택을 위해 거부가 늘어난다. (c) 클라이언트 액션은 Remote Control을 켜야 하고 클라이언트 선택·거부 처리 코드가 필요하다. 실제 current를 판별할 수 있는지는 미확인이다. current가 원격 또는 비어 있으면 명시적 실패 혹은 사용자가 승인한 유일 로컬 후보 선택을 비교한다. 후자는 화면 의도에서 벗어날 수 있어 로컬 판별과 대조 실측이 필요하다. 드라이버 실측(2026-12-08) 3∼5.
- 전경·배경(2·4) — 드라이버 실측 필요. 전경 후보는 AppleScript `show` + `focus:true` (Automation과 스크립트 필요, 대상 세션 표시를 검증), 앱 활성화 + 서버 `focus:true` (추가 사용자 설정은 없지만 활성화만으로 원하는 세션을 보여주는지 미확인), 클라이언트 select + 활성화 (Remote Control과 액션 오류 처리 추가). 순서별 최종 GUI 창과 선택 탭을 대조한다. 배경 후보는 `focus:false` 및 GUI 활성화 호출 생략이다. 권한과 코드 비용이 작지만 기존 앱·창·탭·키보드 유지 및 비활성 블록 준비를 확인해야 한다. 지원 불가 상태를 생성 전에 거부할 경우 UI 안내와 재시도 비용이 생긴다. 드라이버 실측(2026-12-08) 4∼6.
- 설치 경로와 기동(1·2·4·7) — 드라이버 실측 필요. 앱 번들 CLI 우선은 앱 설치와 함께 확인하기 쉽고 환경 설정이 필요 없으나 구동 중인 서버와 버전 호환 여부가 미확인이다. Application Support의 Current 우선은 설치된 서버 사본을 따르지만 첫 실행 전 경로의 유무, 앱 제거 후 잔존 여부, 업데이트 전환 검사가 필요하다. 폴백 순서와 GUI 설치 판정은 앱과 설치 스크립트에 함께 반영한다. 전경에서 LaunchServices 기동 후 준비 대기는 앱 선택까지 가능할 수 있으나 기동·제한 시간 코드가 필요하고 첫 실행 팝업을 측정해야 한다. 서버 자동 기동은 추가 권한이 적고 단순하지만 GUI 표시를 보장하지 않는다. 서버만 돌 때 또는 cold 상태에 배경 실행을 거부하면 키보드 보존 판정은 단순해지고 사용자가 먼저 앱을 열어야 한다. 상태 조회의 autostart 차단과 stale socket·timeout의 CLI 결과도 측정한다. 드라이버 실측(2026-12-08) 1·2.
- 화면 행과 큰 응답(3) — 드라이버 실측 필요. `format:text` 와 `size.rows` 로 끝 행을 자르는 후보는 권한·사용자 설정 비용이 없고 코드가 작으며, trailing blank·wrap·viewport 이동 시 경계가 증명되어야 한다. `modes` 와 alternate screen의 관측 결과로 제한하는 후보는 조회가 늘고 normal-screen 전환에서 거부될 수 있다. `format:vt` 로 화면을 복원하는 후보는 권한 증가는 없지만 파서 표면과 실패 모드가 크다. `max_bytes` 앞부분과 `blob_read` 의 페이지·완료·동일 스냅샷 계약을 확인한다. 증명된 완전 화면에 한해 비교하며, 완결을 판정할 수 없다면 기한 내 제출을 거부하는 비용을 수용할지 결정한다. 큰 스크롤백·축소/확대·빈 줄·동일 문자열·한글이 재현 조건이다. 드라이버 실측(2026-12-08) 8.
- 배치(6) — 드라이버 실측 필요. 기존 비-cmux 행별 탭은 추가 설정·권한이나 전용 배치 구현이 거의 없으나 N=25에서 생성·쓰기의 누적 지연과 실행 중 세션 선택 변화가 있는지 확인한다. 배치 시작 때 한 로컬 세션에 고정하면 행의 목적지는 일관되지만 HostServer 계약과 세션 소멸 시 부분 실패 처리, 프리뷰 검증이 추가된다. 권한과 설정 비용은 선택한 세션 조회 방식에서 상속된다. 어느 경우든 행별 입력·결과 및 부분 실패를 유지한다.
- 쓰기·재시도 경계(1∼3) — 드라이버 실측 필요. `bytes_written` 의 부분 수락·타임아웃 결과와 생성 idempotency 유효 시간, 재시작 뒤 ID의 수명, 새 로그인 셸의 raw 준비 및 권한 거부 표면을 확인한다. 생성의 재시도 범위를 증명하지 못하면 한 번 요청하고 불확실성을 보고하는 선택과, 제한된 동일 키 재시도의 복구 이점을 비교한다. 추가 권한·사용자 설정 비용은 없으며, 재시도는 코드 표면과 부작용 판정 비용을 늘린다. 드라이버 실측(2026-12-08) 6∼10.
