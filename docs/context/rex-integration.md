# Rex integration

The measurements below were made on 2026-12-08 with Rex 1.0.1 / API revision 31.

## Foreground placement uses Rex Remote Control

**Type:** decision
**Status:** active
**Evidence:** confirmed by the Rex foreground and background placement probes
**Source:** user decision on macOS Automation and live Rex placement probes, 2026-12-08
**Revisit when:** the server can make a new tab visible in the local Mac app without a client action, or Remote Control changes its refusal contract

A `session.new_window` call with `focus:true` changed the server's active window, but the new block still had no owner and no desired size after ten seconds. The displayed block had a Mac app owner and a desired size of 306×91. The user chose Rex's own **Remote Control** setting in General for tab selection and declined an AppleScript path that would require macOS Automation permission.

`session.select` made the new tab visible within 124 ms without bringing Rex in front of Finder. This is why foreground placement selects the tab through Remote Control and then activates the app through LaunchServices. A read-only `client.update.status` client action checks permission before creating a tab. With Remote Control disabled the observed refusal was 403 with code `refused`. Checking after creation would leave a tab behind on refusal. With `focus:false`, creation preserved both the frontmost app and the session's active window, so background placement needs neither a client action nor app activation.

## The target comes from the local app's session list

**Type:** decision
**Status:** active
**Evidence:** confirmed by client and session enumeration and an attempted client-side tab creation
**Source:** live Rex client and session probes, 2026-12-08
**Revisit when:** Rex exposes the frontmost local window's session or returns an addressable tab and block from a client-side creation action

The server may have both local and remote clients. A connected client with `info.kind=app`, `info.platform=macos` and `principal.kind=peer` identifies the local Mac app. The probe saw one session when one window was open, and a newly attached window's session appeared last in `session_ids`. A Tailscale-connected iOS app reported `principal.kind=tailscale`. Use the local app's only session or the last in its list. This orders sessions by attachment, so with several windows the chosen session may differ from the window the user last looked at.

`client.tab.new` was tried as a way to target the window the user was viewing. With Finder in front it created a new session instead of adding a tab to the visible Rex session. Its reply only identified `performed_by`, leaving no tab or block ID for command delivery. The server call `session.new_window` addresses a known session and returns an addressable target. It also avoids inheriting the CLI's working directory: the `rex new` and `rex window new` command path uses the caller's directory, while the measured server call without a cwd started the shell at home.

## Tab creation is retried once when its answer is lost

**Type:** decision
**Status:** active
**Evidence:** confirmed by a relay that dropped the answer between the CLI and the live server
**Source:** review finding on PR #112 and a live Rex relay probe, 2026-12-08
**Revisit when:** the CLI changes the exit status or text of a control-stream read failure, or Rex changes what an idempotency key covers

A relay between the CLI and the live server forwarded a `session.new_window` request and then closed the connection instead of passing the answer back. Rex had already created the tab. The CLI exited 1 with `Error: reading API control: reading control message: failed to get reader: failed to read frame header: EOF`. A second call with the same `idempotency_key` returned the same window and block IDs at the same revision, and the session had gained exactly one tab. `rex api describe` states the rule for both `session.new_window` and `session.create`: a call that repeats the key of an earlier successful call to the same method by the same principal, a short time later, creates nothing and returns the earlier response. Only `session.new_window` was measured.

Creation is therefore retried once with the same key in two cases: the CLI process failed to run or was stopped at its timeout, and the CLI reported that it could not read the control stream (exit 1 and the `Error: reading API control: ` prefix). The CLI attaches the session on the same connection before it sends the request, so that message can also mean Rex never saw the request. The same key makes the retry correct in both cases, and the retry is immediate because the contract promises the replay only for a short time. Without the retry the button reported a failure and left an idle tab behind, and pressing it again, with a new key, opened a second one.

An explicit answer is never retried. A rejection arrives in another form, such as exit 3 with `Error: stream response "control-1" failed: session <id> not found (status=404 code=session_not_found)`, and a retry would only be rejected again. A failed dial exits 4 and has sent nothing. The command write is not retried either: a write carries no key, and a command typed twice runs twice.

## Discovery leaves Rex stopped until a foreground request needs it

**Type:** decision
**Status:** active
**Evidence:** confirmed CLI error and focus behavior; foreground cold-start timing and first-window behavior remain unmeasured
**Source:** live Rex CLI and placement probes, 2026-12-08; [tab activation](tab-activation.md)
**Revisit when:** Rex offers a background startup path that preserves keyboard focus, or the CLI changes its exit and error streams

Every CLI call passes `--autostart=false`. The app removes the variables that pick a Rex server or target (`REX_SERVER`, `REX_SESSION`, `REX_BLOCK`, `REX_CLIENT`) and preserves local settings such as `REX_RUNTIME_DIR` that locate this Mac's Rex. Discovery and status checks need to observe an absent server without starting it, and a background request must preserve the user's keyboard focus. With no server the CLI exited 4 and wrote `Error: no Rex server is running at <path>, and autostart is disabled` to stderr. CLI errors are emitted on stderr. A background request without a connected local Mac app is refused before launch, even if a server is available. A foreground request can explicitly launch Rex and wait for the app client and session. The cold-start timing and first-window behavior remain device checks.

The settings window distinguishes four cases because they call for different user actions: Rex is absent, the local Mac app client is unavailable, the client refused Remote Control, or the client is reachable. An available server alone leaves the second case unresolved. Remote Control refusal is an instruction for foreground placement only, since the background server operation never asks the client to select a tab. Terminal Checkout leaves the setting under the user's control.

## Write preserves terminal bytes and requires an explicit target

**Type:** decision
**Status:** active
**Evidence:** confirmed by keyboard-byte and Claude input probes
**Source:** live Rex keyboard, block targeting, and Claude input probes, 2026-12-08
**Revisit when:** Rex changes keyboard encoding, paste framing, or the CLI's default session resolution

With kitty keyboard flag 1, `send-key` encoded Ctrl+U as `CSI 117;5u` instead of the byte Claude expects. The `paste` path wrapped text in bracketed-paste delimiters. Use the block's `write` method (`rex api list` shows `com.superlogical.terminal.write`) for command text, Claude input, and control bytes, carrying user text as UTF-8 JSON on stdin to avoid Foundation's argv and environment normalization. The write response counts bytes accepted by the queue. The shared screen check establishes whether the body became visible before submission.

A block selector `-b` without `-s` resolves in the session of `REX_BLOCK`. An inherited terminal environment can therefore direct a lookup to the caller's session. Pass both session and block IDs, including for screen reads. The local server authenticates by peer UID. A process running as the same user is inside that trust boundary, and explicit routing addresses accidental target selection within it.

## Only the final physical rows can confirm input reflection

**Type:** constraint
**Status:** active
**Evidence:** confirmed by Rex format and blob probes
**Source:** live Rex scrollback and alternate-screen probes, 2026-12-08
**Revisit when:** Rex exposes a viewport-only read or changes format row boundaries or blob offsets

`format` includes scrollback, so finding an input in all returned text could count text outside the viewport. Without unwrapping, the output uses physical rows. Use the final `size.rows` rows. Claude's alternate screen returned the current screen as its content in the probe.

A large result can fail with `too_large` above 960 KiB. Request bounded text and use `blob_read` when the reply provides an ID. With 3,000 lines of scrollback and `max_bytes=2000`, the reply reported 14,310 total bytes and a blob ID. Reading from 300 bytes before the end reached `eof:true`. The probe did not cover an offset inside a multibyte character. If the viewport tail cannot be established, withhold CR rather than using an earlier match as evidence of reflection.
