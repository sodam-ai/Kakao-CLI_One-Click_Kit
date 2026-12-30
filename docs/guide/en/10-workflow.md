<a id="workflow"></a>
## 10. Workflows

To see this as diagrams, open the [README](../../../README.en.md) and go to the "Seeing it in pictures" heading (the "Diagrams" link near the top).

<a id="a-opening-시작bat-version-check-and-numbered-menu"></a>
### A. Opening `2_메뉴열기.bat` (version check and numbered menu)

```text
Double-click 2_메뉴열기.bat
  -> switch the window character table to UTF-8 (chcp 65001)
  -> display the kit title
  -> call kakao.cmd version
       -> powershell -NoProfile -ExecutionPolicy Bypass -File src\kakao.ps1 version
            -> the router (Invoke-KakaoCommand) recognises 'version'
            -> prints "카카오톡 키트 1.13.2", exit code 0
  -> on success, run kakao.cmd menu
       -> show the menu after consent or explain how to give consent
  -> print "Press any key to close" (in Korean) and wait
```

### B. Sending a message (`kakao send`)

Use `kakao.cmd send --room <room> --stdin` with a redirected byte stream. When calling `src/kakao.ps1` directly from PowerShell, a single `-` can replace `--stdin`. Windows PowerShell 5.1 rejects a bare `-` before running a script with `-File` and may print the script path. Use `--stdin` with `-File` and `kakao.cmd`. `--file -` is invalid.

After consent, the kit reads up to 8,192 bytes of strict UTF-8, including an optional BOM. It reads one extra byte to detect overflow. Close the stream within three seconds of the start of reading. The kit removes one final CRLF, LF or CR. The 1,000 UTF-16 code unit limit still applies. A terminal, invalid input or a timeout returns 1. Valid input goes on to the checks in the order below.

```text
kakao send --room <room> (--file <file> or --stdin) [--json]
  0. consent -> option check -> read file or standard input -> person or AI -> run lock
  1. caller check ................. wrong: exit code 1
  2. text check (1000 chars, control chars), shape of the attempt number
  3. human approval lock .......... open since the 2026-12-15 approval (if the approval value is off in the code: exit code 3, no input)
  4. KakaoTalk version lock ....... untried version: exit code 4
  5. allowed list and permissions . AI only in rooms marked "no draft"
  6. --dry-run ends here (only the room, permission and version checks, no text shown, none of the later checks) / otherwise --yes check (AI needs an attempt number)
  7. unresolved mark for the same room (stops AI only, exit code 2) -> 2-second gap, repeated attempt number, same text within 90 seconds -> write the unresolved mark -> save the attempt number
  8. record KakaoTalk version -> open room (stops if the room was already open)
  9. input box check (stops if a draft is seen; asks a person whether it is empty) -> read the room list before sending -> focus check (waits for hands-off if a person clicked the window) -> read the input box once more (stops if text is seen, or if it read as empty at first but cannot be confirmed empty now)
 10. 25-second timer -> record fingerprint of the text -> clipboard -> Ctrl+V -> Enter -> restore clipboard
 11. sent-message check: before any key, read the chat list by export (Ctrl+S) (stops with zero keys if it cannot be read), then compare with the list after sending -> confirmed(0) or unknown(2), never resends by itself
 12. close only the room window the kit opened
 13. only when the result is "confirmed" and it has been shown on screen (or as JSON), remove the mark of this send
```

**When the outcome is unknown, do not send again.** Just before a send starts, the kit writes a room fingerprint (a value from which the name cannot be read) to `state\send-unresolved.json`. If the result is not confirmed, the work stops midway (including stops before any key is typed, such as a draft found or a window already open) or the answer never arrives, the mark stays and an AI cannot send to that room again (`send.unresolvedAttempt`, exit code 2). For a locked room an AI `--dry-run` stops for the same reason. If you got no answer, do not send again with the same number or a new one; a person checks that room in KakaoTalk and then releases it with `kakao send resolve --room <room> --human`. A person's `--human` send is not blocked by this mark. Version 1.6.0 is only file-compatible with this mark file: it does not lock a room, and its own unknown results carry no room information. Before you upgrade from 1.6.0 or downgrade to it, check the room of any unknown result yourself. An AI runs the same command again only when `retry` in the `--json` result is `same`. A send that had to close and reopen the room is never reported as confirmed. If exactly one new message identical to yours appeared, the kit adds a note saying so (`--json`: `data.unconfirmedEvidence`, value `oneMatchingNewMessage`). It is not a success: do not send again; check the room yourself, then release it with `kakao send resolve`. No note does not mean the text was not sent. This note has not been checked on the real KakaoTalk.

### C. Reading chats (`kakao read`, does not operate KakaoTalk)

```text
kakao read <room> [--since 7d] [--last N] [--human]
  1. consent check
  2. option check -> person or AI
  3. allowed list + read permission (AI only rooms with aiRead on)
  4. pick latest.txt or imported.txt .. if neither: exit code 3 (export or import first)
  5. read the file (parser) -> filter by period and count (newest 100 without --last)
  6. print on screen without control characters, with save time and counts (warn after 24 hours)
  7. record: room name and count only (no body)
```

### D. The order in which the gatekeeper allows input (parts ✅, tested with fake parts)

```text
Start of work
  -> wait until the keyboard and mouse are idle (Wait-UserIdle)
  -> make sure no other kit job runs at the same time (named lock)
  -> check the target window: owned by KakaoTalk? exact same title? in front?
  -> is the key in the allowed-key table? is no other key held down? (Hangul/English and Hanja keys excluded)
  -> has no person's input happened since the last input?
  -> run [check + input] together as one action
  If anything is wrong: 0 inputs, a Korean error message, exit code 2
```

### E. Opening a room (parts ✅, tested in real KakaoTalk only in part)

```text
Open-KakaoRoom <room name>
  1. check the allowed list ............ if it fails, do nothing at all
  2. is a window with the same title already open? .. one: reuse it (do not close it); two or more: stop
  3. exactly 1 main window + is the screen the chat list (or a left-over search)? .. if not, stop with no input (read by structure name, scaling does not matter)
     if a search is left over, close it first with 1 Esc ...... if it does not close, stop
  4. wait hands off -> if KakaoTalk is not in front, wait with no input for a person to click it once (if it waited, re-read steps 1-3 from the start) -> open the search (`Ctrl+F`) -> Ctrl+V
  5. is the search open? (read by structure) ........ if not, stop without pressing Enter
  6. press Enter once to open the first result (no mouse click)
  7. is the new window's title word for word the room name? (waits up to 8 s, about 15 s for export)
       same: success / different: close nothing and stop / time is up: stop
     (whether it succeeds or stops, at the end the search in the main window is closed with 1 Esc: only when the search reads as open)
  8. at the end, close only the window the kit opened (never one that was already open)
```

[Back to contents](../../../README.en.md)
