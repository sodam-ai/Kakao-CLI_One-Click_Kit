<a id="run"></a>
## 6. How to run

### Method 1. Command Prompt (cmd)

1. Open the kit folder in File Explorer.
2. Click the address bar at the top, type `cmd` and press Enter.
3. In the black window type `.\kakao.cmd version` and press Enter.

### Method 2. PowerShell or Windows Terminal

In the same folder type `.\kakao.cmd version`. In PowerShell the leading `.\` is required.

<a id="double-click-시작bat-to-check-the-version-and-open-the-menu"></a>
### Double-click `2_메뉴열기.bat` to check the version and open the menu

`2_메뉴열기.bat` runs `kakao.cmd menu` if `kakao.cmd version` succeeds. On first use, close the `2_메뉴열기.bat` window and run `.\kakao.cmd consent --human` yourself in a newly opened PowerShell, then read the notice before deciding whether to agree. After consenting, reopen `2_메뉴열기.bat` to see the menu.

After the final keypress, `2_메뉴열기.bat` returns the version check’s exit code if that check failed, including negative values. Otherwise it returns the menu’s exit code. Missing consent returns 5. Damaged settings or a missing `kakao.cmd` return 3.

The file names changed. The old `설치.bat`, `시작.bat` and `되돌리기.bat` still open. They first show a notice that the name changed together with the new name, then open the new file for you. From now on open the new file. Each of the three new files starts with one line that says what the file does and when to use it.

### Why `.\kakao.cmd` and not `kakao`?

Windows has a security setting (the environment variable `NoDefaultCurrentDirectoryInExePath`) that stops it from finding programs in the current folder by name alone. On this PC its value is 1, so typing only `kakao version` gave a "not recognized" error. PowerShell always requires `.\` regardless of the setting. So it is safe to use **`.\kakao.cmd`, which works in every environment.**

### Running from another folder

Using the full path works from any folder. Example: `D:\KakaoKit\kakao.cmd version`. If the path contains spaces, wrap it in quotation marks.

With global registration (the "Global registration" paragraph in Chapter 7), you can type just `kakao version` in any newly opened command window, from any folder. A person registers it by double-clicking `1_처음한번_등록.bat` (no administrator rights needed; the first time, the person must answer the usage-consent question) and undoes it with `3_등록취소.bat`.

### Environment variables (settings)

An environment variable is a named setting stored in Windows. **The kit itself reads only two, `KAKAO_KIT_HOME` and `KAKAO_NON_INTERACTIVE`**, and all of them are optional. There is no feature that takes secret values such as passwords or tokens from environment variables or files.

| Name | Who sets it | Meaning | Default |
|---|---|---|---|
| `KAKAO_KIT_HOME` | User (optional) | Moves the kit's data folder (settings, records, exports) to this folder. Originally meant for automated tests; also used on a newly installed PC whose default path cannot export chats (see right below). Write a full path that starts with a drive letter. With a relative path, `send` refuses and no work records are kept. | None → `%LOCALAPPDATA%\KakaoKit` |
| `KAKAO_NON_INTERACTIVE` | User or AI tool (optional) | When the text is exactly `1`, `open`, `export` and `send` behave as if `--non-interactive` was added. Other values are ignored. | None → interactive (waits up to 120 seconds for a click) |
| `KAKAO_E2E` | Developer (optional) | A name reserved for running tests that operate the real KakaoTalk when set to `1`. The test helper `Test-E2EEnabled` (`tests\_Load.ps1`) reads this variable and turns on only when the text is exactly `1`. No test uses that helper yet; it is planned to be used from step 7 (⏳). | None → not run |
| `NoDefaultCurrentDirectoryInExePath` | Windows security setting | When `1`, programs in the current folder are not found by name alone. The kit does not change it and you do not need to. | Differs per PC (1 on this PC) |
| `LOCALAPPDATA` | Windows | The base location of the user data folder. | Decided by Windows |

To change `KAKAO_KIT_HOME`, type `set KAKAO_KIT_HOME=D:\KitData` in cmd or `$env:KAKAO_KIT_HOME = 'D:\KitData'` in PowerShell, then run the kit in the same window. It applies only to that window and disappears when you close it.

**A newly installed PC whose Windows user folder name is Korean.** Chat export (`export`) types a path into the save dialog, so the data folder path must use only English letters, digits and symbols. The default location is inside your user folder, so a Korean user name blocks it. Check first with `.\kakao.cmd home check` (it only reads and needs no consent).

- **Only while there is no kit data at all:** **before** opening `1_처음한번_등록.bat` or using any other command, a person creates the Windows user environment variable (a named setting Windows remembers for your account) `KAKAO_KIT_HOME` pointing to an English local folder (for example `C:\KakaoKitData`). Search the Start menu for "Edit environment variables for your account" and choose "New". Then open a **new command window** and run `home check` again. The kit never creates this value for you.
- **If data already exists, do not set it.** The data folder would become a new empty one, so consent, allowed rooms and the duplicate-send record would no longer be seen and the same message could go out again. There is no feature to move the data yet. In that case chat export stays blocked.
- `1_처음한번_등록.bat` first asks for consent and creates the settings file, so if you do it in the other order, `home check` reports that data exists.

### What happens inside when you run it

1. `kakao.cmd` switches that window's character table to UTF-8 (65001). This is so Korean text does not get corrupted, and it applies only to that window.
2. It runs `powershell -NoProfile -ExecutionPolicy Bypass -File src\kakao.ps1 <what you typed>`. `-NoProfile` means personal settings files are not read, and `-ExecutionPolicy Bypass` means scripts are allowed **for this run only.** The computer's security settings are not changed.
3. The router (`src\kakao.ps1`) looks at the first word, runs the command, prints Korean messages and returns an exit code.

### Exit codes (result numbers)

| Number | Meaning | When does it appear? |
|---|---|---|
| 0 | Success | Most normal runs, including `kakao` alone, `help`, `--help`, `-h` and `--version`. After sending is opened, "confirmed" and a preview are also 0. |
| 1 | Wrong usage | An unknown command (similar commands are suggested), a command or sub-command that help does not know, an unknown sub-command or option next to `--help` or `-h`, a wrong or missing option or value (judged before the consent check, so `menu --bogus` before consent is 1, not 5), or a person cancelled by typing the confirmation word wrongly. Up to 1.3.0 this code also covered "before consent", "a room that is not allowed" and "work only a person may do"; since 1.4.0 those are split into 5, 6 and 7 below. |
| 2 | Stopped by a safety device | For example, in `open`, when the screen or window title differs or a person touched the keyboard or mouse. After sending is opened, the result "unknown" is also 2. It is also 2 when an AI `send` stops because the same room still has a send whose outcome is not confirmed, or when the state changes while `send resolve` is running. |
| 3 | Environment problem | No kept export, the KakaoTalk main window not found, a damaged or busy settings file. In code where the send approval value is switched off, `send` would also stop with 3, but the product is approved now, so this case does not appear. |
| 4 | Sending locked because the KakaoTalk version is not verified | The `send` command stops with it on a KakaoTalk version that has not been tried (since the approval lock was released on 2026-12-15, the command now reaches this check). KakaoTalk 26.11.0.5380 on this PC has been on the list since 2026-12-17, so it is not affected (26.9.0.5337 and 26.10.0.5364 are also on the list; another version such as 26.9.1.5339 is affected). |
| 5 | Consent needed | `open`, `export`, `import`, `send`, `read`, `search`, `menu` or `rooms add/remove/set` was called before a person consented with `.\kakao.cmd consent --human`. Nothing is written for it: not one log line, no `logs` folder and no list of created things (`manifest.json`). |
| 6 | No permission | Consent exists, but the room is not on the allowed list, or the room's read, send or export permission or the send mode does not allow it (permission per room). |
| 7 | Only a person may do this | Work that needs `--human` (a person at the keyboard) — `consent`, `rooms add/remove/set`, `import`, `path add/remove`, `uninstall --human`, `send resolve` — was called without `--human`, with input or output redirected, or with `--json` appended. Opening the number menu without a person at the keyboard is also 7. |
| 8 | KakaoTalk is not the front window in non-interactive mode | `open`, `export` or `send` was called with `--non-interactive` (or the environment variable `KAKAO_NON_INTERACTIVE=1`), the kit tried to raise the window (up to 3 times; in non-interactive mode, after a 0.45 s pause, up to 2 more times) without success, and KakaoTalk was still not in front in the waiting step. It stops at once without waiting for a click (a failed check after `Enter` in `send` gives 2, not 8). For `open` and `export`, click the window once and run the same command again (`retry` is `same`). `send` had already saved the attempt number, so it is not retried (`never`) and a person checks in KakaoTalk. |

<details>
<summary><strong>For AI and developers: which number wins when several rows match</strong></summary>

**Which number wins?** When an input matches several rows, the first of this order wins: (1) the command is shaped wrongly (1) → (2) a person-only task with `--json` (7, before the consent check; no logs, no folders; but for `path`, `uninstall` and `consent` a wrong option or an extra value comes first and gives 1) → (3) no consent (5; zero log lines, no `logs` folder, no `manifest.json`) → (4) the room or mode does not allow it (6) → (5) the other safety devices (2, 3, 4, 8). The numbers let an AI choose its next step from `$LASTEXITCODE` alone: 5 needs a person's consent and 7 needs a person at the keyboard; an AI does not retry either on its own. Step (1) includes unknown options, unknown sub-commands (`rooms foo`, `path foo`) and missing values: a call with wrong options stops with 1 before the consent check (which reads the settings) is reached. In the consent check only looking is on the exempt list (`version`, `--version`, `help`, `--help`, `-h`, `status`, `consent`, `login`, `update`, `uninstall` (preview), `rooms list`, `path status`, `home check`) and passes without consent; anything that changes something (`rooms add|remove|set`, `path add|remove`, `uninstall --human`) and any command not on the list needs consent (the default is "consent needed"). The `retry` field of an error JSON depends on the stage: `same` (removing the cause makes the same command safe to run again) is used only for rejections **before** the attempt number of a send is saved, and a stop **after** the number is saved is always `never` even for the same key (for example `room.notAllowed` when the room permission changed in between). On a person's screen the error text gets the fixed table line `다음: …` below it; when the result of a send is unknown (unknown result, a repeated attempt number, the same text within 90 seconds, a late `Enter`, a send that stopped) the line is `다음: 카카오톡에서 직접 확인` (Next: check in KakaoTalk yourself) so that the same text is not sent twice. Commands are shown with the name you can actually type now (`kakao` when the kit folder is on PATH, otherwise `.\kakao.cmd`). A stop without a next command is one where something other than a command comes first, such as a person tidying the windows; the reasons are in the exempt list in the code and a test checks that nothing is missing. Where needed, one more line each explains the permission words, warns about sending (`--dry-run` first, test room only) and says how to try again (none of these are added to `--json`). After the attempt number of a send has been saved, however, a stop drops the "try again" sentences and these extra lines, keeps the reason it stopped and tells you to check that room in KakaoTalk yourself (`kakao send resolve` is for the person who checked).

</details>

How to check: in cmd type `echo %errorlevel%`, in PowerShell type `$LASTEXITCODE`.

[Back to contents](../../../README.en.md)
