# rex-support

- 절차 정본: drive-agent-loop 스킬. 컴팩션이나 세션 교체 뒤에는 스킬과 이 파일을 다시 읽는다.
- 대상: terminal-checkout · `app/` · `extension/` · 설치 및 문서
- 시작 커밋: `1ba5c48`
- 기준 트리: `/Users/choongjaelee/Codes/terminal-checkout/.claude/worktrees/rex-support-review` (`worktree-rex-support-review`) · 작업 트리: `/Users/choongjaelee/Codes/terminal-checkout-rex-support-work` (`rex-support-work`)
- 현재: R2 · 마지막 승격 cf23d19 · cold 2 no — 1‴ 수정 중
- 최근 검증자 판정: 설계 리뷰(드라이버): 반박 8건 반영 — 이 계획으로 시작하는 데 합의한다: yes · 원문 없음(드라이버 직접)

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
- 원자성·부분 실패·롤백 경계 — 전건 검증 뒤 행별 실행·결과 계약을 유지한다. 탭 생성은 요청별 고유 키로 식별하며, 같은 생성 요청만 서버가 보장을 제공하는 범위에서 동일 키로 재시도할 수 있다. 응답이 불확실한 명령 쓰기는 재전송하지 않는다. claude CR은 공통 제출기의 기존 설계대로 실패가 보고되면 다시 보낸다(빈 입력창의 CR은 무해 — D23). 이미 생성된 탭이나 실행된 다른 행을 자동으로 되돌리지 않는다. 명령을 넘기기 전 실패는 기존 실패 응답으로, 타이핑 전달 중 실패는 기존 전달 로그와 정리 경로로 보고한다.
- Remote Control이 꺼진 전경 요청은 탭을 하나도 만들지 않고 실패한다. 호출 순서를 기록하는 단위 테스트로 고정한다.
- 배경 요청의 실행 경로는 클라이언트 액션과 앱 활성화를 하나도 부르지 않는다(설정 창의 읽기 전용 상태 조회는 별개 — D24). 호출 순서를 기록하는 단위 테스트로 고정한다.
- Slack 스레드 단축키는 Rex에서 세션을 정확히 하나 연다. 실기기에서 체크리스트의 Slack 절로 검증한다.

## 상정 행위자 — 누가 이 실패를 일으킬 수 있는가

- 사용자는 여러 Rex 창과 로컬·원격 세션을 오가거나 다른 앱에서 입력을 계속하고, 버튼을 연속으로 누르거나 탭을 닫을 수 있다.
- Chrome 서비스 워커와 확장 페이지는 기존 단일·배치 요청을 보낸다. 행별 입력과 사용자가 입력한 Unicode 텍스트가 앱으로 들어온다.
- 같은 uid의 Rex 서버·로컬 CLI 및 접속 클라이언트는 세션과 블록을 만들고 닫을 수 있다. 목록에는 로컬 GUI와 기타 클라이언트가 함께 나타날 수 있다. 드라이버 실측(2026-12-08).
- 셸·claude·macOS PTY는 초기화 중 canonical/raw 모드를 바꾸고, 화면에 같은 텍스트를 그리거나 스크롤하며, 블록이 살아 있어도 전경 PID가 교체될 수 있다.
- CLI 또는 서버가 늦게 응답하거나 종료·재시작할 수 있다. 생성·쓰기 수락과 응답 수신 사이에 실패할 수 있다.
- 사용자는 Remote Control을 언제든 끌 수 있다. 요청 시점에 액션 거부로 드러난다.
- 다른 Mac의 Rex 앱도 tailscale로 같은 서버에 붙을 수 있다. `principal.kind` 로 거른다(D6).

## 비목표 — 건드리지 않는다

- 원격 호스트·iOS 세션을 명령 실행 대상으로 지원하는 기능, Rex 설정 파일 변경, 별도 권한 우회, 새 in-pane helper.
- 확장의 터미널 선택, Native Messaging 스키마·릴레이·manifest ID, 기존 프리셋이나 변수 검증 변경.
- 기존 터미널의 기본 선택과 배치 배치 방식 변경, cmux 워크스페이스 배치 기능을 Rex에 이식, Slack 핫키나 입력 정책 변경.

## 불변 원칙

- Chrome → relay → 소켓 → 앱 경계를 유지한다. LaunchServices로 실행되는 앱이 모든 실행을 소유한다. Rex의 전경 제어는 Remote Control과 LaunchServices를 사용한다(D5·D7).
- Rex 쪽으로 타이핑하는 명령 본문·claude 입력·Ctrl+U·Backspace·CR은 모두 `com.superlogical.terminal.write` 로 보낸다. 사용자 텍스트는 UTF-8 JSON stdin에 담고 정규화하지 않는다. argv에는 ASCII 메서드·ID·고정 옵션만 두고 환경변수에도 사용자 텍스트를 넣지 않는다. 모든 블록 호출에 세션 ID와 블록 ID를 명시한다. 바이트 수 응답은 큐에 들어간 길이로만 해석한다. 근거는 드라이버 실측(2026-12-08) 7·10이다.
- 명령과 CR의 UTF-8 합계가 1024바이트를 넘으면 raw 모드 확인 전까지 기다리고 기한이 지나면 쓰기 전에 실패한다. 터미널 공통 `shellCommandSendGate` 로 판정한다. cmux의 tty 탐색과 Rex의 블록 모드 관측은 각각 유지한다.
- `screenNeedsPaneProof` 는 false다. `submitClaudeInputs` 의 전경 claude·raw 모드·동일 PID 게이트, 매 입력의 마커 출현과 삭제 검증, 본문 반영 뒤 CR, 종료 정리를 재사용한다. 모든 타이핑 및 정리 바이트는 기존 `send(_:io:)` 의 동일 PID 확인을 거친다. 마커와 본문은 별개이며 CR을 시도한 입력은 다시 타이핑하지 않는다. 화면을 증명할 수 없으면 제출을 보류한다.
- 배경에서 Rex를 앞으로 가져오거나 사용자의 선택 탭을 바꾸지 않는다. 안전하게 배경 생성할 수 없는 상태는 생성 전에 실패로 표시한다. Rex 설정 파일은 앱에서 쓰지 않는다.
- 저장된 터미널 식별자와 폴백, 요청 검증, 배치 결과 순서, 전달 admission 수명 계약을 유지한다. 앱 설정과 상태 조회는 확장과 독립이다.
- 수정은 승인 뒤 시작한다. 회귀 테스트는 가능한 경우 기존 테스트 진입점에서 red→green을 확인한다. AppKit은 공유 `settle` 로 오프스크린에서 검증하고 창을 강제 레이아웃·표시·닫기 하지 않는다. Swift 테스트 게이트는 직렬 실행한다.
- 게이트 판정은 드라이버가 한다. 샌드박스 환경 실패는 결과 원문으로 보고한다. 계획 항목 번호·원장 식별자·루프 용어는 코드·주석·패키지 문서·커밋 본문에 넣지 않는다. 종결 시 계획 파일은 삭제한다. 작업 트리의 기존 변경은 보존하며 amend하지 않는다.

## 배치 점검 (0라운드)

모드: ultrafast

| 점검 | 결과 |
|:--|:--|
| 기준 트리의 worktree ignore | ignored |
| `worktree.baseRef: "head"` 및 기준 HEAD 대조 | head(설정 확인). 두 트리의 시작 HEAD `1ba5c48` |
| 에이전트 첫 보고 | `/Users/choongjaelee/Codes/terminal-checkout-rex-support-work` · `rex-support-work` · `1ba5c48` |
| 병렬 구현자와 계획 편집 담당 | A: /Users/choongjaelee/Codes/terminal-checkout-rex-support-work · rex-support-work · thread 01a252a2-6a2f-7790-9e75-bb4edc267d53 · 항목 1·3·2·4′·4a·6 · 계획 파일 담당 / B: 드라이버 배정 대기 |
| 리포 오버레이와 ignore | 추적되는 파일이라 고치지 않음(드라이버 스크래치에 메모) |
| cmux 패널 | N/A(Rex 안에서 실행) |
| 기준·작업 트리 의존성 동기화 | 해당 없음(외부 의존성 없음) |
| git 밖 로컬 자산 env | 없음 |
| 증분 리뷰 첫 세 번의 소요 | 미실행 |

## 작업 항목

| # | 항목 | 부류 | 확정 결함 | 파일 집합 | 의존 | 상태 | 근거 | 승격 |
|:--|:--|:--|:--|:--|:--|:--|:--|:--|
| 1 | Rex CLI 탐색과 유한한 stdin RPC를 제공한다. 읽기 전용 연결 확인, API/블록 호출 형식, typed 결과·실패, 생성 ID 및 쓰기 바이트 수 검증을 고정한다. 기존 `runProcess(input:)` 를 사용한다. | CLI 전송 | — | 신규 `app/Sources/Core/RexControl.swift` · `app/Tests/CoreTests/RexControlTests.swift` | D11·D12·D15의 CLI·RPC 계약 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → 종료 0, `Build complete! (7.58초)`. 구현 전 동일 빌드 종료 1, `cannot find 'rexCLICandidatePaths' in scope` · 마지막 줄 `error: Build failed`. `/usr/bin/xcrun xctest -XCTest CoreTests.RexControlTests /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/CoreTests.xctest` → 종료 0, `Executed 12 tests, with 0 failures (0 unexpected)`. 리뷰 수정 전 동일 XCTest 종료 1, `Executed 15 tests, with 9 failures (4 unexpected)`. 리뷰 수정 후 동일 XCTest 종료 0, `Executed 15 tests, with 0 failures (0 unexpected)`. 재현 케이스는 `testClientListAllowsMissingInfoAndDefaultsUnknownConnectionState` · `testNewWindowRejectsMissingTargetsButAllowsNullableLaterBlocks` · `testNoServerClassificationRequiresExitFourAndWholeStderr` · `testCLICandidatesKeepInstallerOrderAndDeduplicateDiscoveredBundles`. LaunchServices는 Core 내 `import CoreServices` 와 `LSCopyApplicationURLsForBundleIdentifier` 로 컴파일 확인(`app/Sources/Core/RexControl.swift:1` · `:22`, 패키지 대상은 `app/Package.swift:13`). P1′ 재현은 `testLocalClientFiltersOtherConnectionsAndUsesLastAttachedSession`. 드라이버 재실행: swift test CoreTests 572 + AppTests 239 pass (P1′ 이전 트리) | |
| 1′ | 블록 메서드 이름을 CLI가 받는 짧은 이름으로 | CLI 전송 | 실기기에서 write 거부(D19) | `app/Sources/Core/RexControl.swift` · 테스트 · `CLAUDE.md` · `docs/context/rex-integration.md` | 1의 RPC 계약 | cleared | 드라이버 재실행: swift test CoreTests 593 + AppTests 241 pass · 갈래 B 구현 | 3f77455 |
| 1″ | rex CLI 호출 환경에서 REX_ 변수를 지운다 | CLI 전송 | cold B1(D21) | `app/Sources/Core/RexControl.swift` · `app/Tests/CoreTests/RexControlTests.swift` · `CLAUDE.md` · `docs/context/rex-integration.md` | 1′ | cleared | `swift build --build-tests` red 종료 1 (`rexRPCEnvironment` 미정의), 구현 후 종료 0 `Build complete! (11.01초)` · `CoreTests.RexControlTests` 15개·실패 0, `testRPCEnvironmentDropsRexContextButKeepsOtherVariables`. | ece8372 |
| 1‴ | rex CLI 호출에서 대상 선택 변수만 지운다 | CLI 전송 | cold 2 B2(D25) | `app/Sources/Core/RexControl.swift` · `app/Tests/CoreTests/RexControlTests.swift` · `CLAUDE.md` · `docs/context/rex-integration.md` | 1″ | verified | `testRPCEnvironmentDropsOnlyRexTargetVariables` 수정 전 1개 실패(로컬 위치 변수 누락), 수정 후 `RexControlTests` 15개 통과 · 컴파일 종료 0, `Build complete! (9.98초)` | |
| 3 | Rex 핸들에 CLI와 세션·블록을 고정한다. 블록 `process.child.pid` 에서 tty를 확인하고 기존 ps/stty 검사, 터미널 열 수, 블록 화면 읽기와 쓰기를 `ClaudeSessionIO` 에 연결한다. D10에 따라 화면의 마지막 물리 행을 복원하고, 끝을 확인할 수 없으면 제출을 보류한다. | claude 전달 | — | `app/Sources/Core/ClaudeInjector.swift` · 신규 `app/Sources/Core/RexClaudeIO.swift` · `app/Tests/CoreTests/RexClaudeIOTests.swift` | 1의 RPC·ID 계약 · D10·D13 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → 구현 전 종료 1, `cannot find type 'RexClaudeIO' in scope`, 마지막 줄 `error: Build failed`. 구현 후 종료 0, `Build complete! (5.39초)`. `/usr/bin/xcrun xctest -XCTest CoreTests.RexClaudeIOTests /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/CoreTests.xctest` → 종료 0, `Executed 9 tests, with 0 failures (0 unexpected)`; 같은 명령의 `CoreTests.RexControlTests` → 종료 0, `Executed 15 tests, with 0 failures (0 unexpected)`. D17 수정 전 동일 RexClaudeIOTests 종료 1, 9개 중 실패 3개. 수정 후 컴파일 종료 0, `Build complete! (21.04초)`; RexClaudeIOTests 9개·RexControlTests 15개, 둘 다 종료 0·실패 0개. 드라이버 대조: 이음매·tty·write 확인, 끝 읽기는 D17로 수정 | |
| 3′ | 화면 읽기에서 format 앞뒤 size가 같을 때만 화면으로 인정 | claude 전달 | cold A3(D22) | `app/Sources/Core/RexClaudeIO.swift` · `app/Tests/CoreTests/RexClaudeIOTests.swift` | 3 | cleared | `swift build --build-tests` 종료 0 `Build complete! (5.73초)` · `xctest -XCTest CoreTests.RexClaudeIOTests` 10개, `CoreTests.RexControlTests` 15개, 각각 종료 0·실패 0. `testResizeDuringScreenReadDiscardsTheOldInputCopy` 수정 전 종료 1, 옛 입력 사본 반환 및 두 번째 size 누락으로 단언 2개 실패. | cf23d19 |
| 2 | D6∼D9·D12의 세션 선택·기동·탭 생성·활성화를 독립 실행 함수에 구현한다. 전경 Remote Control 거부 시 탭 생성 전에 실패하고, 배경은 클라이언트 액션과 활성화 없이 생성하는 호출 순서를 단위 테스트로 고정한다. 공유 raw 게이트를 통과한 뒤 ID 쌍으로 명령과 CR을 쓴다. | 탭 실행 | — | `app/Sources/Core/{CmuxControl,CmuxGroupedExecution,TerminalRunner}.swift` · 신규 `app/Sources/Core/RexLaunch.swift` · `app/Tests/CoreTests/CmuxTests.swift` · 신규 `app/Tests/CoreTests/RexLaunchTests.swift` | 1의 RPC·ID 계약 · 3의 핸들 생성자 · D6∼D9·D12 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → 구현 전 종료 1, `cannot find 'runInRex' in scope` · `error: Build failed`. 구현 후 종료 0, `Build complete! (3.98초)`. `/usr/bin/xcrun xctest -XCTest CoreTests.RexLaunchTests /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/CoreTests.xctest` → 종료 0, 8개 · 실패 0. 같은 명령의 `CoreTests.CmuxTests` → 종료 0, 49개 · 실패 0. 드라이버 대조: 호출 순서·거절·재시도 계약 확인 | |
| 4 | `Terminal.rex` 저장 식별자, 실행·`claudeInputBlocker` 분기와 모든 App의 exhaustive switch를 같은 승격에서 연결한다. 설정 자동 감지와 복원, General 팝업·Terminal Test·연결 상태, 공유 문제 영역과 프리뷰를 연결한다. 설치·GUI·서버·권한 상태를 확정 정책에 맞춰 구분하고, 조회가 앱이나 서버를 의도치 않게 시작하지 않게 한다. 기존 감지 순서 뒤에 Rex를 추가하는 초안이다. | 설정 및 상태 | — | `app/Sources/Core/{Terminal,TerminalRunner}.swift` · `app/Tests/CoreTests/CoreTests.swift` (`TerminalIdentifierTests`) · `app/Sources/App/{Settings,PermissionChecker,SetupWindowController,SetupWindowGeneralPane,SetupWindowSharedPanel,SetupWindowPreviewView,SetupWindowPresentation,Localization}.swift` · `app/Tests/AppTests/{SetupWindowTestSupport,SetupWindowPresentationTests,SetupWindowGeneralPaneTests,SetupWindowSharedPanelTests}.swift` · 신규 `app/Tests/AppTests/RexDetectionTests.swift` | 1의 감지·연결 계약, 2의 실행 함수와 오류, 5의 앱 문구 키 | dropped | 4′·4a로 나눔 | |
| 4′ | Core의 `Terminal.rex` 저장값·디스패치·`claudeInputBlocker` 와 저장값 오라클을 연결한다. App 표시 이름을 단일화하고 CLI 설치 감지와 Core 상태 분류·App 상태 제공자·General indicator 및 5개 로케일을 연결한다. | 터미널 연결 | — | `app/Sources/Core/{Terminal,TerminalRunner,RexControl}.swift` · `app/Tests/CoreTests/{CoreTests,RexControlTests}.swift` · `app/Sources/App/{PermissionChecker,SetupWindowController,SetupWindowGeneralPane,SetupWindowSharedPanel,SetupWindowPreviewView,SetupWindowPresentation}.swift` · `app/Sources/App/Resources/{en,ko,ja,zh-Hans,zh-Hant}.lproj/Localizable.strings` · `app/Tests/AppTests/SetupWindowGeneralCompressionTests.swift` | 2의 실행·오류 계약 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → red exit 1, `value of type 'Terminal' has no member 'displayName'`. Build exit 0, `Build complete! (5.23초)`. `/usr/bin/xcrun xctest -XCTest <Target>.<Class> /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/<Target>.xctest` → TerminalIdentifierTests 2 · RexControlTests 16 · SetupWindowGeneralCompressionTests 4 · LocalizationCatalogTests 7. 모두 종료 0·실패 0. 드라이버 대조: 상태 넷의 분류·조회가 앱·서버를 띄우지 않음(--autostart=false·1초 timeout) 확인 | a809f28 · 9c21dee |
| 4a | 공유 문제 영역과 Connection Details의 Rex 상태·다시 확인·사용자 요청 시 Rex 열기, 오류 현지화, 자동 감지 순서를 연결한다. General·GitHub 프리뷰와 Terminal Test의 기존 분기를 검증한다. | 설정 및 상태 | — | `app/Sources/App/{Settings,SetupWindowController,SetupWindowGeneralPane,SetupWindowSharedPanel,SetupWindowPresentation,Localization}.swift` · `app/Sources/App/Resources/{en,ko,ja,zh-Hans,zh-Hant}.lproj/Localizable.strings` · `app/Tests/AppTests/{RexSettingsTests,SetupWindowPresentationTests,SetupWindowGeneralPaneTests,SetupWindowControllerActionTests}.swift` | 4′의 통합 디스패치 · 1의 조회 계약 · D11·D14 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → 구현 전 종료 1, `extra argument 'rex' in call` · `error: Build failed`; 구현 후 종료 0, `Build complete! (4.78초)`. `/usr/bin/xcrun xctest -XCTest AppTests.<Class> /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/AppTests.xctest` → CatalogueOwnershipTests 6 · LocalizationCatalogTests 7 · RexSettingsTests 2 · SetupWindowPresentationTests 35 · SetupWindowGeneralPaneTests 16 · SetupWindowSharedPanelTests 11 · SetupWindowControllerActionTests 9 · CmuxDetectionTests 6. 모두 종료 0·실패 0. 드라이버 게이트: swift test CoreTests 593 + AppTests 248 pass · node --test 427 pass. | bb1287f |
| 4a′ | Terminal Test가 After running 선택을 지킨다 | 설정 및 상태 | cold B3: Rex+Keep current screen에서 Terminal Test가 전경으로 실행 — Remote Control이 꺼져 있으면 배경이면 될 일이 권한 오류로 실패, 켜져 있으면 탭을 선택하고 Rex를 활성화 | `app/Sources/App/SetupWindowController.swift` · `app/Tests/AppTests/SetupWindowControllerActionTests.swift` | 4a·2 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → 종료 0, `Build complete! (5.43초)`. `/usr/bin/xcrun xctest -XCTest AppTests.SetupWindowControllerActionTests /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/AppTests.xctest` → 종료 0, 10개·실패 0. 수정 전 `testTerminalTestUsesStoredBackgroundActivation` 단건 종료 1, `XCTAssertEqual failed: ("foreground") is not equal to ("background")`. | 6ace56a |
| 5 | 앱의 5개 `Localizable.strings` 에 상태·안내·실행 실패 문구를 연결한다. AppleScript 채택 시 `NSAppleEventsUsageDescription` 본문과 5개 `InfoPlist.strings` 및 현재 권한 요청 흐름을 대조한다. | 앱 현지화 | — | `app/Sources/App/Resources/{en,ko,ja,zh-Hans,zh-Hant}.lproj/{Localizable,InfoPlist}.strings` · 필요 시 `app/Info.plist` · 신규 `app/Tests/AppTests/RexLocalizationTests.swift` | 세션·기동 정책 및 앱 문구 키 확정 | dropped | 4a에 합침 — 카탈로그 게이트 | |
| 6 | Rex 배치가 기존 비-cmux 행별 실행 경로를 사용함을 HostProtocolTests의 기존 계약에서 고정한다. | 배치 | — | `app/Tests/AppTests/{HostProtocolTests,SetupWindowControllerActionTests,SetupWindowGeneralCompressionTests}.swift` | 4a의 설정 동작 · 4′의 디스패치 · 3의 전달 핸들 | cleared | `/usr/bin/env CLANG_MODULE_CACHE_PATH=/Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-clang-cache /usr/bin/swift build --build-tests --disable-sandbox --package-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/app --scratch-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build --cache-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-cache --config-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-config --security-path /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-security` → 종료 0, `Build complete! (2.36초)`. `/usr/bin/xcrun xctest -XCTest AppTests.HostProtocolTests/testNonCmuxBatchKeepsPerItemRunnerAndDoesNotUseGroupedHook /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/tc-swift-build/out/Products/Debug/AppTests.xctest` → 종료 1, `creating the socket failed: Operation not permitted` (`app/Sources/App/HostServer.swift:180`, 경로 단언에 도달하지 못함). 드라이버 실기기: batch N=2 배경 — items 두 개 success, 탭 rex-batch-1·rex-batch-2 순서, 보던 탭 유지 | de33460 |
| 8 | 확장 설명 `extDescription` 의 지원 목록에 Rex를 추가하고 검토된 5개 카탈로그의 라이브 핀을 갱신한다. | 확장 현지화 | — | `extension/_locales/{en,ko,ja,zh_CN,zh_TW}/messages.json` · `tools/check-locales.js` 의 라이브 핀 | — | cleared | 드라이버 재실행: node --test 427 pass · node tools/check-locales.js exit 0 · swift test CoreTests 560 + AppTests 239 pass | c1ca5f4 |
| 7 | Rex만 설치된 경우에도 설치 사전 점검을 통과시키고 전체 설치 후보 안내를 맞춘다. 앱을 띄우지 않고 D11의 탐색 계약과 맞춘다. | 설치 사전 점검 | — | `install.sh` | B의 8 · D11 | cleared | 드라이버 재실행: bash -n 0 · 감지 시험 11/11 PASS | 75f3b2d |
| 10 | 실측으로 선택한 Rex 경계와 기각 근거를 남긴다. 공통 탭 활성화 규칙의 Rex 적용은 기존 주제에 연결한다. | 설계 기록 | — | `CLAUDE.md` · `docs/context/{index,tab-activation}.md` · 신규 `docs/context/rex-integration.md` | B의 7 · D5∼D14 · A의 2·4a 동작 | cleared | 드라이버 대조: 원장 D1∼D16과 일치 · node --test 427 pass | b587c56 |
| 9 | 지원 표·설치·After running·Known limits·문제 해결의 Rex 안내를 4개 언어에 일치시킨다. 다중 창에서는 마지막으로 붙은 세션을 택하는 한계와 전경 전용 Remote Control 요구를 설명한다. | 사용자 문서 | — | `README.md` · `README.ko.md` · `README.ja.md` · `README.zh-Hant.md` | B의 10 · D5∼D14 · A의 2·4a 동작 | cleared | 드라이버 대조: 네 README 467/468줄 대응 · node --test 427 pass | 8559b5c |
| 9′ | README·체크리스트가 설정 창의 Rex 문구를 그대로 인용 | 사용자 문서 | — | `README.md` · `README.ko.md` · `README.ja.md` · `README.zh-Hant.md` · `docs/new-terminal-checklist.md` | 4a | cleared | node --test 427 pass · 네 README 467/468줄 | 4fbe041 |
| 11 | Rex 단독 설치, 상태 전환, 다중 창의 마지막 세션, cold/server-only, 전경·배경, 바이트 경계, 큰 스크롤백과 교체된 claude, 배치 결과를 실기기 체크에 추가한다. Slack 절에서 단축키가 Rex 세션을 정확히 하나 여는지 확인한다. | 실기기 체크리스트 | — | `docs/new-terminal-checklist.md` | B의 9 · D5∼D14 · A의 2·4a 동작 | cleared | node --test 427 pass | a3d415d |

갈래 A(코드, 이 clone)는 1 → 3 → 2 → 4′ → 4a → 6 순으로 진행한다. 갈래 B(문서, 드라이버가 만드는 별도 clone)는 8 → 7 → 10 → 9 → 11 순으로 진행한다. B는 D5∼D14를 기준으로 진행하고 A의 2·4a 동작이 바뀌면 문서와 체크리스트를 맞춘다. 계획 파일은 A 담당만 수정한다. 정정은 기존 행 뒤에 개정 행으로 추가한다. 상태는 `todo → wip → claimed → verified → cleared → agreed` 로 진행하며 `verified` 이후와 `dropped` 판정은 드라이버가 맡는다. 근거에는 재실행 명령, 실행 건수와 결과를 적는다.

## 결정 원장

원장 행은 드라이버가 문구를 지정한 것만 적는다. 구현자가 발의한 사항은 「열린 질문」에 적는다.

| # | 유형 | 주장/위험 | 결정 | 근거 (명령·수치·경로 · SHA 또는 리뷰 번호) | 잔여 불확실성 |
|:--|:--|:--|:--|:--|:--|
| D1 | 드라이버 | 키 이벤트가 kitty 모드에서 Ctrl+U를 바꾸고 paste가 감싸며 argv·환경변수가 Unicode를 바꿀 수 있다 | write 전용, 사용자 텍스트는 JSON stdin, 블록에는 세션 ID도 명시 | 드라이버 실측(2026-12-08) 7·10 · `CLAUDE.md:85` | 부분 쓰기·응답 유실 형식 및 관측 |
| D2 | 드라이버 | 배경 전달의 입력 대상과 반영을 증명해야 한다 | ID로 화면을 읽고 `screenNeedsPaneProof=false`. 기존 입력 게이트·마커·정리를 재사용 | 드라이버 실측(2026-12-08) 7∼10 · `app/Sources/Core/ClaudeInjector.swift` | 현재 화면의 경계 |
| D3 | 드라이버 | canonical 버퍼에서 긴 명령과 CR이 잘릴 수 있다 | cmux와 같은 1024바이트 계약을 적용 | 드라이버 실측(2026-12-08) 8·9 · `app/Sources/Core/CmuxControl.swift:226` | Rex 새 블록의 관측 타이밍 |
| D4 | 드라이버 | 앱의 소유 범위를 Rex 설정까지 넓힐 수 있다 | 앱은 Rex 설정 파일을 쓰지 않는다 | 사용자 지시 · 드라이버 실측(2026-12-08) 2·5 | 선택 경로에 따라 Remote Control을 사용자 안내에 포함할지 결정 |
| D5 | 사용자 | 서버 API의 `session.new_window` focus:true는 서버 쪽 active window만 바꾸고 Rex.app 화면은 그 탭을 띄우지 않을 수 있다 | Rex.app이 새 탭을 보여 주는 제어 경로는 Rex 설정 General의 **Remote Control** 이다. macOS 자동화 권한(AppleScript)은 쓰지 않는다 | 사용자 결정(2026-12-08, R0 보고 회신) · 드라이버 실측(2026-12-08): 사용자 세션에 focus:true로 만든 탭의 블록이 10초 동안 owner null·desired [] (80x24) — 표시 중인 사용자 블록은 owner가 Mac 앱이고 desired 306x91. Remote Control이 꺼져 있으면 클라이언트 액션은 403 refused | Remote Control로 새 탭을 보여 주는 액션과 대상 창(세션) 선택은 드라이버 측정 전 |
| D6 | 드라이버 | 새 탭을 넣을 세션을 서버 API로 정해야 한다(D5로 AppleScript 제외) | 로컬 Mac 앱 클라이언트 = `client.list` 에서 info.kind "app"·info.platform "macos"·principal.kind "peer"·connection_state "connected" 인 것. 대상 세션 = 그 클라이언트의 `session_ids` — 하나면 그것, 여럿이면 목록의 마지막 | 드라이버 실측(2026-12-08): 창 하나일 때 session_ids는 보이는 세션 하나. `client.window.new` 로 연 창의 세션은 목록 끝에 붙었다. tailscale로 붙은 iOS 앱은 principal.kind "tailscale" | 창이 여럿이면 목록 순서는 붙은 순서일 뿐 앞 창을 알려 주지 않는다 — README Known limits와 실기기 체크로 남긴다 |
| D7 | 드라이버 | 서버의 focus:true만으로는 Rex.app이 새 탭을 띄우지 않는다 | 전경: 만들기 전에 무해한 클라이언트 액션 `client.update.status` 로 Remote Control을 확인하고, 거부(code=refused)면 아무것도 만들지 않고 Remote Control 안내와 함께 실패한다. 통과하면 `session.new_window` focus:true → `client.perform session.select {session_id, window_id}` → LaunchServices로 Rex 활성화. 배경: `session.new_window` focus:false 만 — 클라이언트 액션·앱 활성화 없음, Remote Control 불필요 | 드라이버 실측(2026-12-08): session.select는 124ms 안에 그 탭을 띄웠고(블록 owner가 Mac 앱, 306x91) Finder가 앞일 때 Rex를 앞으로 가져오지 않았다. client.update.status는 업데이트 상태를 돌려준다. focus:false는 앞 앱과 세션의 active window를 바꾸지 않았다 | 없음 |
| D8 | 드라이버 | Rex.app이 안 떠 있거나 로컬 Mac 앱 클라이언트가 없다 | 전경: `open -b com.superlogical.rex` 로 띄우고 정해진 시간 안에 로컬 앱 클라이언트와 세션을 기다린다. 클라이언트에 세션이 없으면 `session.create` 후 D7 흐름. 배경: 띄우지 않고 기존 `TerminalError.backgroundNeedsARunningTerminal` 로 거절한다(WezTerm과 같은 규칙 — docs/context/tab-activation.md) | 드라이버 판단 · 기존 규칙 `app/Sources/Core/TerminalRunner.swift:143` | Rex를 끈 상태의 기동 시간·첫 창은 측정 전(사용자의 Rex를 끌 수 없다) — 실기기 체크 |
| D9 | 드라이버 | 클라이언트 액션 `client.tab.new` 로 "보고 있는 창"에 탭을 만들 수 있다 | 기각 — 쓰지 않는다 | 드라이버 실측(2026-12-08): 결과는 {performed_by}뿐(ID 없음)이고, Rex가 뒤에 있을 때(Finder 앞) 보이는 세션에 탭을 더하지 않고 새 세션을 만들었다 | 없음 |
| D10 | 드라이버 | `format` 은 scrollback까지 주고 960KiB를 넘으면 too_large다 | 화면 = `format` text(max_bytes 지정)의 끝 `size.rows` 줄. 응답에 id가 있으면 `blob_read {id, offset}` 로 끝부분을 읽는다. 끝을 못 읽으면 화면을 증명할 수 없는 것으로 보고 CR을 보내지 않는다 | 드라이버 실측(2026-12-08): unwrap 없는 출력은 물리 행 단위. claude는 alternate screen이라 content = 화면. 3000줄 scrollback에서 max_bytes 2000 → total 14310·id 1, blob_read(offset total-300)가 끝까지 읽고 eof true | 오프셋이 다바이트 문자 중간일 때의 응답은 측정 전 — 구현 측정 |
| D11 | 드라이버 | GUI 앱 PATH에는 rex가 없다 | CLI = LaunchServices로 `com.superlogical.rex` 앱을 찾아 `Contents/Helpers/Rex Server.rex/Contents/MacOS/rex`, 없으면 `~/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex`. 상태 조회는 `--autostart=false` 를 붙이고 앱을 띄우지 않는다 | 드라이버 실측(2026-12-08): 두 CLI 모두 rex 1.0.1 commit fd6318a·API revision 31. `--autostart=false` 문법 동작 | 서버가 꺼졌을 때 --autostart=false의 오류 형태는 측정 전 |
| D12 | 드라이버 | `rex new`·`rex window new` 는 CLI 프로세스의 cwd로 셸을 띄운다 | 탭은 `rex api call session.new_window -` (JSON stdin, 옵션 명시)로만 만든다. 요청마다 새 `idempotency_key` | 드라이버 실측(2026-12-08): `rex new` 의 셸은 호출자 cwd에서, cwd 없는 session.new_window의 셸은 홈에서 시작했다 | idempotency 유효 시간은 문서상 "a short time" — 재시도는 즉시 한 번만 |
| D13 | 드라이버 | claude 입력 전달 절차가 Rex에서 성립하는가 | 기존 절차 그대로 쓴다 | 드라이버 실측(2026-12-08, Claude Code가 alternate screen으로 실행): write로 넣은 마커가 화면에 나타나고 Ctrl+U로 지워진다. `!` 는 Ctrl+U 뒤 남고 Backspace로 풀린다(한 write에 같이 보내도 동작). 새 셸은 약 1.1초 뒤 raw, `claude\r` 뒤 243ms에 전경 claude·raw | 없음 |
| D14 | 드라이버 | 설정 창이 Rex 상태를 어떻게 보이는가 | 상태 넷: notInstalled(앱 없음) · notRunning(로컬 Mac 앱 클라이언트 없음) · remoteControlOff(클라이언트 액션 거부) · reachable. remoteControlOff는 "전경 탭에 필요"로 안내하고 배경 실행은 막지 않는다. 조회는 앱·서버를 띄우지 않는다(D11) | 드라이버 판단 · cmux 상태 구분 선례(`docs/context/cmux-integration.md`) | 없음 |
| D15 | 드라이버 | CLI의 `--autostart`(기본 true)는 서버가 없으면 앱 없이 서버를 띄운다 — 아무도 보지 않는 세션이 생길 수 있다 | 앱이 부르는 모든 rex 호출에 `--autostart=false` 를 붙인다. 서버 기동은 Rex.app의 몫이다(D8) | 드라이버 판단 · `--autostart=false` 문법 실측(2026-12-08, 서버 가동 중 exit 0) | 서버가 없을 때의 오류 문구는 측정 전 — 분류는 닫힌 쪽(일반 실패)으로 |
| D16 | 드라이버 | 서버가 없을 때 --autostart=false 호출의 실패 형태 | exit 4 · stderr "Error: no Rex server is running at <경로>, and autostart is disabled" 를 서버 없음으로 분류한다 | 드라이버 실측(2026-12-08): 존재하지 않는 소켓 경로로 whoami → exit 4, 오류는 stderr | 실제 Rex 서버를 끈 상태의 문구는 소켓 경로만 다를 것으로 보지만 미측정 |
| D17 | 드라이버 | blob_read의 total·offset 단위와 문자 중간 오프셋 | total·offset은 원문 UTF-8 바이트다(JSON 이스케이프 전). 문자 중간 오프셋은 잘린 바이트마다 U+FFFD를 돌려준다 → 끝 읽기는 한 페이지로 eof까지 읽고(max_bytes는 상한 983040, 시작은 total에서 원문 64KiB 앞) 첫 줄을 버린다. 내용 속 U+FFFD는 정상 화면일 수 있어 거부 사유가 아니다 | 드라이버 실측(2026-12-08): 따옴표·역슬래시·한글 60줄 → 원문 UTF-8 2295B, JSON 이스케이프 2478B, format(max_bytes 500).total 2295. 400B 페이지 7번을 원문 바이트로 이어 읽으면 원문과 일치·eof. 3바이트 문자의 둘째 바이트 오프셋 → data가 U+FFFD U+FFFD로 시작 | 없음 |
| D18 | 드라이버 | 드라이버 게이트의 간헐 실패 | 원인을 특정할 때까지 승격마다 게이트를 출력 파일로 남기고, 다시 나오면 그 출력으로 분류한다 | 드라이버 실측(2026-12-08): b707887에서 swift test 4회 중 1회가 AppTests 도중 exit 1(출력 178779B에서 잘림, 정상 실행은 214979B), 이어진 3회는 통과 | 원인 미상 — AppKit 테스트의 알려진 경합(CLAUDE.md)일 수 있으나 미확인 |
| D19 | 드라이버 | 블록 메서드를 rex api list의 전체 이름으로 불렀다 | rex block call은 블록의 짧은 이름(write·process·input_mode·size·format·blob_read)만 받는다. 전체 이름은 api list의 표기다 — 드라이버가 배정문에 잘못 옮긴 이름이 테스트에도 그대로 들어가 단위 테스트가 결함을 덮었다 | 드라이버 실측(2026-12-08, 빌드한 앱의 headless 서버로 실제 요청): 배경 탭 생성 뒤 쓰기에서 "block 68de8c has no method \"com.superlogical.terminal.write\"; methods: blob_read, …, write" | 실기기 종단 시험이 유일한 방어선 — 체크리스트의 버전 인상 항목이 메서드 목록을 다시 본다 |
| D20 | 드라이버 | 루프 테스트 심사 | 남김 49개 · 삭제 2개 | /Users/choongjaelee/Codes/terminal-checkout-rex-support-work/.git/test-review.md (드라이버가 스크래치로 복사) | 없음 |
| D21 | 사용자 | 앱이 물려받은 REX_SERVER 등으로 다른 Rex 서버에 갈 수 있다(cold B1 — 앱을 Rex 탭에서 직접 실행할 때만) | 이번 PR에 포함 — 앱은 항상 이 Mac에 떠 있는 Rex로 간다. rex CLI를 부를 때 REX_ 로 시작하는 환경변수를 지운다 | 사용자 결정(2026-12-08: "기존에 떠 있던 데 뜨면 된다") · cold review 1 재현: REX_SERVER가 없는 소켓을 가리키면 exit 4 "Error: REX_SERVER: no Rex server is running …" 이 일반 실패로 분류되고 전경 기동을 시도하지 않음 · 드라이버 확인: install.sh는 open으로 띄워 상속하지 않고 launchctl getenv REX_SERVER는 비어 있음 | 없음 |
| D22 | 사용자 | size와 format 사이에 창 크기가 바뀌면 옛 행 수로 화면을 잘라 scrollback의 사본을 반영으로 오인할 수 있다(cold A3) | 이번 PR에 포함 — format 앞뒤의 size가 같을 때만 화면으로 인정한다 | 사용자 결정(2026-12-08) · cold review 1 재현(주입 대역): size 3행 → 화면 2행으로 변경 → 옛 사본이 끝에서 셋째 행 → CR 전송 | claude가 alternate screen이면 scrollback이 오지 않아 해당 없음(측정한 2.1.339) |
| D23 | 사용자 | CR 전송이 실패로 보고되면 공통 제출기가 CR을 다시 보낸다(cold B2) — 첫 CR이 실제로 전달됐고 그 사이 사용자가 그 탭에 초안을 치면 초안이 제출될 수 있다 | 기존 공통 설계 유지 — 고치지 않는다. 「완료의 정의」의 "응답이 불확실한 … claude CR은 재전송하지 않는다"는 문장이 기존 설계와 어긋났으므로 바로잡는다 | 사용자 결정(2026-12-08: "사용자가 중간에 메시지는 안 칠 것") · `app/Sources/Core/ClaudeInjector.swift` 의 submitConfirmedInput 주석(빈 입력창의 CR은 무해 — 측정) | 모든 터미널 공통 잔여 — PR 본문에 기록 |
| D24 | 드라이버 | cold 2 B1: 설정 창의 Rex 상태 조회가 client.update.status(클라이언트 액션)를 부른다 — 배경 요청 뒤의 새로고침에서도 | 기각 — 결함 아님. "배경은 클라이언트 액션 0회"는 요청 실행 경로(runInRex)의 계약이고 테스트가 그것을 고정한다. 상태 조회는 Remote Control 여부를 아는 유일한 수단(D14)이고 읽기 전용이라 화면·포커스를 바꾸지 않는다 | 드라이버 실측(2026-12-08): client.update.status를 여러 번 호출하는 동안 세션의 active window·앞 앱 불변 · cold 2 원문도 "읽기 전용" | 없음 |
| D25 | 드라이버 | cold 2 B2: REX_ 변수 전부 삭제가 REX_RUNTIME_DIR까지 지워, 기본 소켓 경로가 너무 긴 계정의 로컬 서버에 닿지 못한다 | 대상을 고르는 변수만 지운다 — REX_SERVER·REX_SESSION·REX_BLOCK·REX_CLIENT. 로컬 Rex의 위치·설정 변수(REX_RUNTIME_DIR·REX_HOME·REX_CONFIG 등)는 남긴다 | 드라이버 실측(2026-12-08): Rex 탭이 넣는 변수는 REX_BIN_DIR·REX_BLOCK·REX_SERVER. rex 바이너리 문자열에 대상 선택 이름 REX_SERVER·REX_SESSION·REX_BLOCK·REX_CLIENT, 위치 이름 REX_HOME·REX_RUNTIME_DIR·REX_CONFIG · cold 2 재현: REX_RUNTIME_DIR을 지우면 139바이트 기본 경로에서 실패 | 직전 수정(D21)에서 난 발견 — 1회 |
| D26 | 드라이버 | cold 2 B3: Rex만 있는 Mac에서 Rex.app이 표준 위치 밖이고 한 번도 실행하지 않았으면 install.sh 사전 점검이 실패한다 | 잔여 — install.sh는 다른 터미널도 고정 위치로 감지한다. Rex를 한 번 실행하면 Application Support의 서버 사본이 후보에 든다 | `install.sh` 의 iTerm2·WezTerm·Warp 감지 줄 · cold 2 재현(`$HOME/Applications/Developer Tools/Rex.app`) | PR 본문에 기록 |
| D27 | 드라이버 | cold 2 A: (1) 화면 높이가 읽기 도중 줄었다가 두 번째 size 전에 원래 값으로 돌아오면 scrollback 일치로 CR (2) 1024바이트 초과 명령에서 raw 관측과 write 사이에 tty가 canonical로 바뀌면 잘린 채 성공 | 잔여 — (1)은 한 읽기 안의 이중 리사이즈, (2)는 cmux와 같은 게이트의 확인∼전송 창 | cold 2 재현(주입 대역·실제 PTY) | PR 본문에 기록 |

## 전수 소탕 표

| 대상 | 판정 | 코드로 알 수 없는 이유 또는 `파일:행` |
|:--|:--|:--|
| 저장값·터미널 디스패치·전달 거부 | 변경 4′ | `app/Sources/Core/Terminal.swift:17` · `app/Sources/Core/TerminalRunner.swift:105` · `app/Sources/Core/TerminalRunner.swift:332` |
| cli/stdin·AppleScript | 변경 1·2, 기존 실행 헬퍼 재사용 | `app/Sources/Core/TerminalRunner.swift:191` · `app/Sources/Core/AppleScriptSupport.swift:6` |
| Rex API argv | 확인 — 고정 메서드·옵션 | `app/Sources/Core/RexControl.swift:78` |
| Rex 블록 argv | 확인 — 고정 메서드·옵션과 ASCII 검증을 통과한 세션·블록 ID | `app/Sources/Core/RexControl.swift:82` |
| Rex 사용자 텍스트 및 환경변수 | 확인 — 두 호출 분기의 인자는 단일 JSON stdin 경로로 전달되고 환경변수 인수는 전달하지 않는다 | `app/Sources/Core/RexControl.swift:116` · `:141` · `app/Sources/Core/TerminalRunner.swift:191` |
| Rex CLI 탐색 | 확인 — 시스템·홈 앱 경로 → 중복을 뺀 LaunchServices 경로 → Current 서버 사본 | `app/Sources/Core/RexControl.swift:6` · `:22` |
| Rex 실행 CLI 환경 | 변경 1″ | `RexRPC.init(cliPath:)` 의 단일 runProcess가 `rexRPCEnvironment` 를 사용한다. 시작/선택·쓰기·화면 읽기·상태 조회 모두 이 초기화 경로를 사용한다. `app/Sources/Core/RexControl.swift:107` · `app/Sources/Core/RexLaunch.swift:6` · `app/Sources/App/PermissionChecker.swift:86` · `app/Sources/Core/ClaudeInjector.swift:1129` · `:1433` · `:1490` |
| Rex 탐색 및 비 CLI 프로세스 | 확인 | `install.sh` 의 Rex 후보는 실행 파일 검사에만 사용된다. LaunchServices의 open과 tty의 ps·stty는 Rex CLI 환경 필터 대상이 아니다. |
| Rex `client.list` 응답·Client·Info·Principal | 스키마 대조 | 필수 `client_id`·`principal` 을 읽고 `connected_at` 은 사용하지 않는다. `info`·`kind`·`platform` 누락·null은 앱 증거 없음, `connection_state` 누락·unknown은 연결, `lost` 는 제외, `session_ids` 누락·null은 빈 목록. `app/Sources/Core/RexControl.swift:194` |
| Rex `session.new_window` 응답 | 스키마 대조 | 필수 nullable `window_id`·`block_ids` 를 읽고 `revision` 은 사용하지 않는다. 창·목록·첫 블록이 null이거나 첫 블록이 없으면 대상을 정할 수 없어 실패. 두 번째 이후 nullable 원소는 대상 선택에 영향 없음. `app/Sources/Core/RexControl.swift:245` |
| Rex `process` 응답·Child | 스키마 대조 | 필수 nullable `last_exit` 와 nullable·생략 가능 `foreground`·`ancestors` 는 사용하지 않는다. `child` 누락·null은 PID 없음, 유효하지 않은 PID는 실패. `app/Sources/Core/RexControl.swift:261` |
| Rex `write` 응답 | 스키마 대조 | 필수 `bytes_written` 누락·null·음수 또는 UTF-8 길이 불일치는 실패. `app/Sources/Core/RexControl.swift:273` |
| Rex `input_mode` 응답 | 스키마 대조 | 필수 `canonical` 누락·null은 모드 확인 실패. 필수 `echo`·`signals` 는 사용하지 않는다. `app/Sources/Core/RexControl.swift:284` |
| Rex `size` 응답 | 스키마 대조 | 필수 `columns`·`rows` 누락·null·비양수는 실패. 필수 `cell_width_px`·`cell_height_px`·nullable `owner`·`desired` 는 사용하지 않는다. `app/Sources/Core/RexControl.swift:289` |
| Rex `format` 응답 | 스키마 대조 | 필수 `content` 누락·null은 실패. `id`·`total`·`eof` 누락·null은 메타데이터 없음으로 읽는다. `id` 가 있는데 `total` 을 모르면 끝 위치를 확인할 수 없어 실패. `app/Sources/Core/RexControl.swift:301` |
| Rex `blob_read` 응답 | 스키마 대조 | 필수 `id`·`data`·`total`·`eof` 누락·null은 실패. `eof:false` 는 아직 끝을 읽지 못한 응답으로 전달한다. `app/Sources/Core/RexControl.swift:319` |
| Rex `client.perform` 응답 | 스키마 대조 | JSON 객체 파서. 필수 `performed_by` 누락·null·잘못된 ID는 실패. `result` 생략은 결과 없는 승인으로 처리하고, 제공된 값은 측정된 객체 형태를 요구한다. `app/Sources/Core/RexControl.swift:347` |
| Rex 서버 없음 stderr | 확인 — D16의 exit 4와 전체 메시지 일치만 typed 실패 | `app/Sources/Core/RexControl.swift:88` |
| App 터미널 표시 이름 정본 | 변경 4′ | `Terminal.displayName` 이 여섯 이름을 반환한다. `app/Sources/App/SetupWindowPresentation.swift:566` |
| App 표시 이름 소비자 | 변경 4′ | General 팝업과 기존 상세 행 제목, 공유 문제 제목(cmux 채널 포함), General·GitHub·Slack 프리뷰가 같은 이름을 쓴다. `app/Sources/App/SetupWindowGeneralPane.swift:357` · `:607` · `app/Sources/App/SetupWindowSharedPanel.swift:377` · `:524` · `app/Sources/App/SetupWindowPreviewView.swift:148` · `:308` · `:378` |
| App의 나머지 터미널 이름 문자열 | 확인 | Swift 문자열 리터럴 검색에서 표시 이름 정본 밖에 남은 일치 값 `cmux` 는 설정 파일 디렉터리 경로다. 기존 카탈로그 문장은 번역된 UI 문구다. `app/Sources/App/CmuxConfigHelp.swift:14` |
| Rex 설치 및 General 상태 | 변경 4′ | CLI 검색과 선택된 Rex의 상태 제공자. 서버 없음·모호함·연결 실패는 사용 가능한 연결 없음, 명시적 거부만 Remote Control 경고. 1초 timeout씩, autostart 없음. `app/Sources/Core/RexControl.swift:240` · `app/Sources/App/PermissionChecker.swift:80` · `app/Sources/App/SetupWindowController.swift:768` |
| Rex 공유 문제 | 변경 4a | 미설치는 기존 selectedTerminalNotInstalled를 재사용한다. 연결 불가와 Remote Control 거부는 별개로, 거부는 전경 선택 때만 공유 경고를 띄운다. 배경은 Remote Control과 무관하다. `app/Sources/App/SetupWindowPresentation.swift:405` · `:442` · `app/Sources/App/SetupWindowSharedPanel.swift:445` |
| Rex Connection Details·문제 액션 | 변경 4a | 기존 선택 터미널 행의 네 상태와 다시 확인을 사용한다. Rex 열기는 공유 문제 영역에서 사용자가 누를 때만 LaunchServices로 전달한다. `app/Sources/App/SetupWindowGeneralPane.swift:149` · `:611` · `app/Sources/App/SetupWindowController.swift:1407` |
| Rex 오류·Terminal Test·프리뷰 | 확인 및 변경 4a | Terminal Test는 기존 localizedErrorMessage 경로로 네 Rex 오류를 그린다. General은 기존 새 탭, GitHub는 행마다 새 탭의 분기를 사용한다. `app/Sources/App/Localization.swift:274` · `app/Sources/App/SetupWindowGeneralPane.swift:665` · `app/Sources/App/SetupWindowPresentation.swift:515` |
| Rex 자동 감지·카탈로그 | 변경 4a | 저장값이 없을 때만 기존 터미널 뒤에 Rex를 검사한다. 시작점 1ba5c48 대비 새 키 11개 모두 각 로케일 내 같은 값 없음. `app/Sources/App/Settings.swift:9` |
| 공통 셸 게이트 | 변경 2 | `shellCommandSendGate` 및 `ShellCommandSendGate`. 별칭 제거. grouped API도 `ShellCommandSendGate` 를 직접 사용. `app/Sources/Core/CmuxControl.swift:229` · `app/Sources/Core/CmuxGroupedExecution.swift:9` |
| 공통 셸 대기와 cmux 직접·그룹 실행 | 변경 2 | `awaitShellReading` 이 공통 반복을 맡고 `cmuxAwaitShellReading` 이 기존 tty 및 stty 관측을 넘긴다. `app/Sources/Core/TerminalRunner.swift:518` · `:536` · `:678` · `app/Sources/Core/CmuxGroupedExecution.swift:944` |
| Rex 탭 실행 | 변경 2 | 전경 생성 전 Remote Control 확인, 배경에서는 앱 기동과 클라이언트 액션 없이 생성. 블록 input_mode와 공통 게이트를 거쳐 write 한 번. `app/Sources/Core/RexLaunch.swift:17` · `:61` |
| 셸 게이트 테스트·문서·App 참조 | 확인 | `app/Tests/CoreTests/CmuxTests.swift:570` 과 `docs/context/cmux-integration.md:116` 의 함수 이름 갱신. `docs/plans/cmux-placement-preset.md:156` 의 cmux 어댑터 이름은 유지. App과 `CLAUDE.md` 에 변경 심벌 사용 없음. |
| `TerminalSessionHandle.screenNeedsPaneProof` | 확인 | Rex는 세션 ID와 블록 ID로 화면을 읽는다. Warp 전용 포커스와 Accessibility 조건에 들어가지 않는다. `app/Sources/Core/ClaudeInjector.swift:18` |
| `deliverClaudeInputs` 핸들 분기 | 변경 3 | Rex의 process→ps 경로가 완성된 tty 경로를 반환한다. 공통 게이트는 그 경로에서 basename을 분리해 쓰며 접두를 다시 붙이지 않는다. `app/Sources/Core/ClaudeInjector.swift:1120` |
| `sendKeys` 핸들 분기 | 변경 3 | Rex는 write와 UTF-8 바이트 응답 검증을 사용한다. 블록이 닫히면 전송 실패를 로그로 남긴다. `app/Sources/Core/ClaudeInjector.swift:1383` |
| `screenText` 핸들 분기 및 `onDeliveryEnd` | 변경 3 | Rex의 화면 로그는 한 블록을 읽는 동기 전달 안에서만 유지하고 성공·종료 때 지운다. cmux 전역 억제 정책과 수명을 그대로 유지한다. `app/Sources/Core/ClaudeInjector.swift:1194` · `:1455` |
| `ClaudeDelivery` 등록과 Warp 정리 분기 | 확인 | admission 예약·등록·종료는 핸들 종류와 무관하다. 도움 프로세스 소켓 추출·종료는 Warp 전용이며 Rex에는 도움 프로세스가 없다. `app/Sources/Core/ClaudeInjector.swift:869` · `:899` · `:978` · `:1057` · `:1114` |
| Core 실행 및 App 핸들 전달 | 확인 | TerminalRunner의 dispatch는 `Terminal` 을, HostServer 배치 분기는 `Result` 를 분기한다. HostServer는 성공 핸들을 그대로 전달하고 CmuxGroupedExecution은 cmux 핸들의 생산자다. `app/Sources/Core/TerminalRunner.swift:332` · `app/Sources/Core/CmuxGroupedExecution.swift:434` · `app/Sources/App/HostServer.swift:377` · `:484` |
| ClaudeInputPlan·Request 단건·Native Messaging | 기존 경로 재사용 | 단일 평문은 claude 시작 인자로 렌더링되며 렌더된 셸 명령은 Rex CLI stdin으로 간다. |
| Request 검증·HostServer·CmuxGroupedExecution | 6에서 비-cmux 분기 검증 | `app/Sources/Core/Request.swift:314` · `app/Sources/App/HostServer.swift:233` |
| Rex 배치 경로 | 확인 6 | `app/Sources/Core/Terminal.swift:33` 에서 Rex의 cmuxChannel은 nil. `app/Sources/App/HostServer.swift:234` 는 cmux 채널에만 grouped 실행을 넘긴다. Rex는 `app/Sources/Core/Request.swift:392` 의 행별 처리와 `app/Sources/App/HostServer.swift:377` 의 터미널 호출을 사용한다. 기존 HostProtocolTests의 비-cmux 계약에 Rex를 추가했다. |
| GitHub 버튼 및 Rex 등 행별 배치 | 확인 | `Settings.tabActivation` 을 요청 단위로 읽고 각 executePreparedRequest에 넘긴다. `app/Sources/App/HostServer.swift:229` · `:284` · `:377` |
| cmux 그룹 배치 | 확인 | 같은 요청의 선택을 grouped 실행에 넘긴다. `app/Sources/App/HostServer.swift:229` · `:239` · `:455` |
| Slack 단축키 | 확인 | `Settings.tabActivation` 을 읽어 공용 실행 경로에 넘긴다. `app/Sources/App/HostServer.swift:330` · `:340` · `:377` |
| Terminal Test | 변경 4a′ | 클릭 시 `Settings.tabActivation` 을 캡처하고 효과와 `runInTerminal` 에 명시적으로 넘긴다. `app/Sources/App/SetupWindowController.swift:321` · `:1436` |
| Warp 활성화 예외 | 확인 | Core의 Warp 분기는 `activation` 없이 `runInWarp` 로 들어가 항상 전경 동작을 유지한다. `app/Sources/Core/TerminalRunner.swift:361` |
| HostProtocolTests 배치 | 수정 | 표준 defaults의 terminal 원래 객체를 저장하고 defer에서 복원한다. 값이 없으면 키를 제거한다. `app/Tests/AppTests/HostProtocolTests.swift:1436` |
| 설정 창 상태·액션 테스트 | 수정 | `SetupWindowGeneralCompressionTests` 와 `SetupWindowControllerActionTests` 는 공용 fixture가 바꾼 defaults를 원래 객체로 복원한다. Rex 상태 provider는 테스트별 defer, 설치·cmux·자동화·Accessibility provider는 기존 tearDown에서 복원한다. `app/Tests/AppTests/SetupWindowGeneralCompressionTests.swift` · `app/Tests/AppTests/SetupWindowControllerActionTests.swift` |
| 현지화·순수 테스트 | 확인 | RexSettingsTests와 GeneralPaneTests는 AppLocalization 전역값을 복원한다. SetupWindowPresentationTests 및 이번 루프의 Core 테스트 변경은 표준 defaults나 전역 provider에 쓰지 않는다. |
| 설정 복원·탐지·권한·상태 | 변경 4′·4a | `app/Sources/App/PermissionChecker.swift:23` · `app/Sources/App/SetupWindowController.swift:746` |
| General·공유 문제·프리뷰·연결 팝오버·GitHub 배치 | 변경 4a·6 | `app/Sources/App/SetupWindowGeneralPane.swift:564` · `app/Sources/App/SetupWindowSharedPanel.swift:410` · `app/Sources/App/SetupWindowPresentation.swift:510` |
| 인스톨러·README·개발 근거·실기기 체크 | 변경 7·9·10·11 | `install.sh:35` · `docs/new-terminal-checklist.md` |
| 확장 5개 카탈로그·검수 핀 | 변경 8 | `extension/_locales/en/messages.json:6` · `tools/check-locales.js:28` · `tests/i18n.test.js:801` |
| `ext_field_claudeInputs_hint` · manifest · Slack 핫키 | 기존 계약 유지 | 입력 힌트의 권한 문장은 Warp 전용이다. manifest는 `extDescription` 키를 참조하고, Slack은 자체 argv 계획 뒤 공통 터미널 실행 경로를 쓴다. |

## 라운드 로그

### R0

#### 설계 리뷰 — 50b1bc7 · 드라이버 직접 · 왕복 0

- 반박: R0-1 세션·표시·기동·화면·CLI 미결정 / R0-2 앱 문구 단독 승격 불가 / R0-3 항목 순서와 4의 크기 / R0-4 상태 구분 / R0-5 완료 정의 / R0-6 행위자 / R0-7 병렬 갈래 / R0-8 배치 점검
- 처리: 전부 반영 — D6∼D14 추가, 5·4 dropped, 4′·4a 신설
- 실측: Remote Control 켠 뒤 드라이버 실측 — D6·D7·D9·D10·D13 근거 칸
- 판정: 이 계획으로 시작하는 데 합의한다: yes

### R1

#### 리뷰 1 — 증분 · c1ca5f4 (항목 8) · 승격 07:53 · 드라이버 직접 · 왕복 0

- 차단: 없음
- 수정: 항목 8 — extDescription 5개 로케일과 카탈로그 해시 핀 (배정 07:45 · 완료 07:46)
- 실측: node --test 427 pass · check-locales exit 0 · swift test CoreTests 560 + AppTests 239 pass
- 판정: 항목 8 범위 확인 — 우회할 새 표면 없음 → 항목 8 cleared

#### 리뷰 2 — 증분 · 75f3b2d (항목 7) · 드라이버 직접

- 차단: 없음
- 수정: 항목 7 — Rex 단독 설치 감지
- 실측: bash -n 0 · 감지 시험 11/11 PASS
- 판정: 항목 7 범위 확인 → cleared

#### 리뷰 3 — 증분 · 62174b5 (항목 1) · 드라이버 직접

- 차단: client.list의 info 없는 원소로 해석 실패, 서버 없음 미분류, lost 상태를 연결로 봄(승격 전 수정)
- 수정: 항목 1 — 선택 필드, 서버 없음 분류, lost 상태 처리
- 실측: swift test CoreTests 575 + AppTests 239 pass
- 판정: 항목 1 차단 확인 — 우회 없음 → cleared

#### 리뷰 4 — 증분 · b587c56·8559b5c (항목 10·9) · 드라이버 직접

- 차단: README 곡선 아포스트로피·Updating 문장(승격 전 수정)
- 수정: 항목 10·9 — Rex 설계 기록과 네 README
- 실측: 원장 D1∼D16과 일치 · 네 README 467/468줄 대응 · node --test 427 pass
- 판정: → cleared

#### 리뷰 5 — 증분 · a3d415d (항목 11) · 드라이버 직접

- 차단: 없음
- 수정: 항목 11 — Rex 실기기 체크리스트
- 실측: node --test 427 pass
- 판정: → cleared

#### 리뷰 6 — 증분 · b707887 (항목 3) · 드라이버 직접 · 왕복 0

- 차단: blob 끝 읽기가 문자 중간 오프셋의 U+FFFD를 거부(승격 전 수정, D17)
- 수정: 항목 3 — 한 페이지 eof 읽기·첫 줄 버림
- 실측: swift test CoreTests 584 + AppTests 239 pass ×3
- 판정: 항목 3 차단 확인 — 우회 없음 → cleared

#### 리뷰 7 — 증분 · d6ce289 (항목 2) · 드라이버 직접 · 왕복 0

- 차단: 호환용 별칭 CmuxCommandGate 잔존(승격 전 제거)
- 수정: 항목 2 — runInRex, 공통 셸 게이트
- 실측: swift test CoreTests 592 + AppTests 239 pass
- 판정: 항목 2 범위 확인 — 우회 없음 → cleared

#### 리뷰 8 — 증분 · a809f28∼9c21dee (항목 4′) · 드라이버 직접 · 왕복 1

- 차단: 같은 문장 'Reachable'이 cmux·Rex 두 키에(5개 로케일)
- 수정: 공용 키 app.setup.general.status.reachable 하나로
- 실측: swift test CoreTests 593 + AppTests 241 pass
- 판정: 항목 4′ 차단 확인 — 우회 없음 → cleared

#### 리뷰 9 — 증분 · 3f77455 (항목 1′) · 드라이버 직접 · 왕복 0

- 차단: 실기기 write 거부(D19)
- 수정: 갈래 B — RexBlockMethod 짧은 이름, 문서 표기
- 실측: swift test CoreTests 593 + AppTests 241 pass
- 판정: 1′ 차단 확인 → cleared, 실기기 재시험은 드라이버

#### 실기기 종단 — 3f77455 빌드 · 드라이버 직접

- 차단: 없음(3f77455 이전 빌드에서 D19)
- 수정: —
- 실측: 배경: {success:true}·보던 탭 유지·{cd} 체인과 명령 실행(cwd ~/Codes/terminal-checkout). 배경 claude 입력 '!echo rex-typed-ok': tty 0.1s → claude ready 1.6s → CR 4.1s → sent 1 of 1, 화면에 출력. 전경: Finder 앞 → Rex 앞으로, 새 탭이 active·앱이 표시(306x91), 명령 실행
- 판정: 실기기에서 배경·전경·타이핑 전달 동작 확인

#### 리뷰 10 — 증분 · bb1287f (항목 4a) · 드라이버 직접 · 왕복 0

- 차단: 없음
- 수정: 항목 4a
- 실측: swift test CoreTests 593 + AppTests 248 pass
- 판정: 항목 4a 범위 확인 — 우회 없음 → cleared

#### 리뷰 11 — 증분 · 4fbe041·de33460 (항목 9′·6) · 드라이버 직접 · 왕복 1

- 차단: 배치 테스트가 저장 터미널을 rex로 남김(승격 전 복원)
- 수정: 항목 6 — Rex 행마다 경로 단언, 테스트 기본값 복원; 9′ — README·체크리스트 UI 문구
- 실측: swift test CoreTests 593 + AppTests 248 pass · 실기기 batch N=2 통과
- 판정: 항목 6·9′ 범위 확인 → cleared

### R2

#### cold review 1 — 5125f5f · read_codex 새 스레드 01a252dc-2ff5-75e1-822c-54bc5a4e8957 · 16분 · 원문 /tmp/tc-rex-support/cold-1.json

- 차단: B3 Terminal Test가 After running 무시(드라이버 확인 → 4a′). 그 밖의 지적은 드라이버 실측으로 재분류: B1 REX_* 상속(install.sh의 open 실행에선 생기지 않음 — 사용자 처분 대기), B2 CR 응답 유실 재전송(모든 터미널 공통 설계 — 사용자 처분 대기), A1 셸 교체 경합·A2 서버 재시작 중복 생성·A4 선택 직전 Remote Control 끔(잔여), A3 크기 경합(사용자 처분 대기)
- 수정: 4a′
- 실측: SetupWindowControllerActionTests 10 pass
- 판정: 이 구현에 합의하는가: no (cold)

#### cold review 2 — cf23d19 · read_codex 새 스레드 01a2535c-c477-74a2-988e-2bac0b33f36f · 23분 · 원문 /tmp/tc-rex-support/cold-2.json

- 차단: B2 REX_ 전부 삭제가 REX_RUNTIME_DIR까지 지움(직전 수정 D21에서 난 발견 — 1회) → 1‴. B1 설정 창 상태 조회의 읽기 전용 클라이언트 액션(D24 기각), B3 install.sh 고정 후보(D26 잔여), A 크기 복원 경합·raw→canonical 경합(D27 잔여)
- 수정: 1‴
- 실측: RexControlTests 15 pass
- 판정: 이 구현에 합의하는가: no (cold 2)

## 열린 질문

- 배치 중 Rex 대상 세션 변경(사용자 처분) — 행마다 `client.list` 로 마지막 부착 세션을 다시 선택한다. 배치 중 사용자가 창을 바꾸고 그 사이 마지막 부착 세션이 달라지면 행들이 서로 다른 세션으로 갈 수 있다. 이번 동작은 비-cmux 행별 경로로 확정하며 배치 전용 세션 고정은 후속 검토로 남긴다. `app/Sources/Core/RexLaunch.swift:98`.
- 쓰기 일부 수락과 응답 유실(1∼3) — 드라이버 실측 필요. `bytes_written` 의 부분 수락·타임아웃 결과와 서버 재시작 뒤 ID 수명을 확인한다. 탭 생성 재시도 정책은 D12를 따른다.
- 조건에 맞는 로컬 Mac 앱 클라이언트가 동시에 둘 이상일 때의 대상 선택 — 드라이버 실측 필요. 현재 파서는 모호한 타겟을 고르는 대신 일반 실행 흐름으로 넘길 수 있는 typed 실패를 반환한다. 여러 세션이 붙은 단일 클라이언트에는 D6을 적용한다.
