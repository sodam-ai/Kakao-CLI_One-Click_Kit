# What changed (CHANGELOG)

This file lists, in plain words, what changed in each version of the KakaoTalk Kit (Kakao-CLI One-Click Kit). **The newest entries are at the top.** More detail is in [Chapter 14 of the guide](README.en.md#changelog), and the Korean guide is [README.md](README.md). This file is the English edition of the Korean [CHANGELOG.md](CHANGELOG.md): it translates the recent versions, and the older versions are linked at the end.

> Every version is a **personal-use pre-release**. The owner makes it for their own use, but anyone can download it because the repository is public. It is not a formal release, and it is not yet a finished product you can use in daily life. It is an unofficial tool with no connection to the company that makes KakaoTalk. Sending messages was opened in `v1.2.0` by the user's approval. A person confirmed that 7 real `kakao send` sends (2026-12-18 and 12-22) arrived, and the kit itself confirmed 0.

## v1.13.5 (2027-01-03, pre-release to be published after merge)

<details>
<summary>Show details</summary>

This is the version after `v1.13.4`. It stops chats from being kept beyond a link hidden behind an alias drive. It is a candidate that has not been published yet. The kit version shown on screen is `카카오톡 키트 1.13.5`. There are 1897 declared automated tests. It was checked only with made-up data and temporary folders.

- **Problem:** when `KAKAO_KIT_HOME` (the setting that moves the data folder) was on a drive made with `subst` (a Windows feature that maps a folder to a drive letter) and there was a junction (a link to another folder) above it, `export` and `import` did not see the link and kept the chat beyond it.
- **Fix:** the keeping place of export and import is checked the same way as the send records. A drive other than the system drive must be connected straight to a disk volume of this PC, otherwise nothing is kept (`export.storeUnverified`, `import.storeFailed`, exit code 3). The cleanup of old copies and temporary files also deletes nothing it cannot check.
- **What changes for you (caution):** a data folder on an alias drive is now refused. Saving can also be blocked on RAM disks or removable devices that used to work but that Windows does not report as an ordinary disk volume, and on a PC where the drive information cannot be read. In that case set `KAKAO_KIT_HOME` to an ordinary folder on a disk of this PC (your current data must be in that folder to carry over; the kit does not move it for you). The steps are under "What to do when it is blocked" in [Chapter 7 of the guide](docs/guide/en/07-usage.md#u-open).
- **Unchanged:** the keys pressed and their order, data folders on the system drive, `read` and `search`.
- **Remaining limits:** another program swapping a folder after the check cannot be prevented. `read` and `search` can still read a copy kept beyond a link. It has not been checked with a real KakaoTalk.

</details>

## v1.13.4 (2027-01-02, pre-release published)

<details>
<summary>Show details</summary>

This is the version after `v1.13.3`. It changes no behaviour and only adds a diagnostic record. It was published as a pre-release on 2027-01-02. The kit version shown on screen is `카카오톡 키트 1.13.4`. There are 1893 declared automated tests. It was checked only with fake parts.

- **Added:** one line is written to the diagnostic file `kakao.log` where a left-over search is closed while opening a room, and where the search is closed as opening the room ends (a step shared by `open`, `export` and `send`). It records the kind of screen before and after closing, whether Esc was sent, refused or unknown, and whether the KakaoTalk main window was visible, using only fixed words and reason codes. No room name, window title or chat content is written.
- **Added (`export` only):** when it got as far as exporting from a room window the kit opened, the visibility of the same main window is read two more times and two lines are written, for example `mainShown at=afterExport main=yes` and `mainShown at=afterRoomClose main=no` (the value is `yes`, `no` or `unknown`).
- **When each value is read:** `mainBefore` on entering the place that closes the search, before the screen is read (before Esc); `mainAfter` as that place ends (if Esc was sent, after a short wait and a second screen read); `afterExport` right after the export succeeded or stopped, before the room close request; `afterRoomClose` after the room close request and the check that the room window is gone (up to about 3 seconds), also when closing fails. If opening the room stops there are no `mainShown` lines, and `open` and `send` do not write them.
- **What 'visible' means:** only the Windows visible property of the window. It can be `yes` while the window is covered by another one or minimised, and it does not tell whether the window is in front or has the keyboard focus.
- **Unchanged:** the keys pressed, their order, the conditions for stopping, the exit codes and the behaviour of `send`. If the record cannot be written, the save flow does not change (a notice that logging failed may be added).
- **Why:** the cause of the known problem in 1.13.3 (the KakaoTalk main window was hidden after a save) was not confirmed. This record is for telling the cause apart if it happens again; these lines only narrow down the interval in which the visibility changed. A person's input or KakaoTalk itself may also act in the same interval, so they cannot establish that Esc was the cause, and this version does not fix that problem.
- **Not checked:** how this line looks with a real KakaoTalk, and why the main window was hidden. Which window had the keyboard focus is not recorded, and a window hidden after the last read leaves no record.

</details>

## v1.13.3 (2027-01-02, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.13.2`. It was published as a pre-release on 2027-01-02. The kit version shown on screen is `카카오톡 키트 1.13.3`. There are 1879 declared automated tests. The automated tests used only fake parts and reading the desktop window.

- **Fixed:** on a real PC, 1.13.2 could not confirm the screen scale of the completion window after a save (diagnostic record `done-window-skip why=scale`), so the `알 수 없는 새 카카오톡 창` (unknown new KakaoTalk window) notice still appeared. Once the kit has used the screen reading feature (UI Automation), the scaling setting of the whole process can no longer be changed. The kit now changes only the state of the current thread for a moment, reads the window size and the screen scale together, and restores it right away. If they cannot be read, or the state cannot be restored, the notice appears as before.
- **Unchanged:** the conditions for leaving the notice out other than the scale check, no press or close of the window, and the behaviour of `send`.
- **How the scale is checked:** The screen scale is accepted only when two different ways of reading it give the same value; if they differ or cannot be read, the notice appears as before.
- **Real check:** After publication, on 2027-01-02, 1 save in a test chat room (0 sends) succeeded and the notice did not appear. The diagnostic record has `known=done-window` and no `done-window-skip`, which confirms that the window was judged to be the completion window (window size 300x227). This was checked just 1 time, on one PC (a 150% display); screens with other scales have not been checked.
- **Known issue:** after the same run the KakaoTalk main window was hidden. The cause has not been determined.

</details>

## v1.13.2 (2026-12-30, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.13.1`. It was published as a pre-release on 2026-12-30. The kit version shown on screen is `카카오톡 키트 1.13.2`. There are 1865 declared automated tests. It was checked only with fake windows and fake parts. The full automated test run had 2387 passed, 0 failed and 0 skipped, with temporary folders and fake windows.

- **The completion window after a save:** when `export` saved successfully, the kit never had to ask the save window to close, and the only new window matches the observed conditions of the KakaoTalk export completion window, the `알 수 없는 새 카카오톡 창` (unknown new KakaoTalk window) notice is left out. The window class, empty title, same process as the room window, ownership by that room window and size must all match (what is inside the window is not read). Right before leaving the notice out, the kit reads the window list once more and checks that this window is the only new one. If the kit asked the save window to close, any one differs or cannot be read, or the screen scale or that fresh window list cannot be confirmed, the notice appears as before. No press or close of a window was added, and `send` is unchanged.
- **Not checked:** whether this notice goes away in real KakaoTalk, and real windows at a display scale other than 100%.

</details>

## v1.13.1 (2026-12-30, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.13.0`. It was published as a pre-release on 2026-12-30. The kit version shown on screen is `카카오톡 키트 1.13.1`. There are 1847 declared automated tests. The full automated test run had 2369 passed, 0 failed and 0 skipped, with temporary folders and fake windows. In a test chat room on the real KakaoTalk 26.11.0.5380, saving succeeded all 3 times, with 0 sends.

- **One more line when it stops:** when `export` stops partway through a run, a line that begins with `저장 멈춤(...)` (saving stopped) is added. It does not appear when the run is refused before any key because of wrong input, consent or permission. It says whether keys were pressed (not pressed, pressed, or unknown) and what you should do. There are 8 messages and none contains the room name. The exit code does not change, and with `--json` the line goes to standard error only; it is a separate stream from the result, so which one you see first is not fixed.
- **Waiting for the room window:** only `export` now waits about 15 seconds instead of 8 (it counts checks, so the time spent looking at windows can make it longer). No key, click or retry is added. `open` and `send` are unchanged.
- **2 message fixes:** the warning that the search screen could not be closed no longer says the room was opened (shared by `export`, `open` and `send`; it can appear when the room did not open). The keeping-failure message now says the file could not be kept completely and that some files may already be saved. Behavior is unchanged.
- **Good to know:** in the real saves: All 3 times the notice `내보내기를 정리할 때 알 수 없는 새 카카오톡 창이나 남은 저장창이 보였습니다` (an unknown new KakaoTalk window or a leftover save window was seen while cleaning up) appeared too. No leftover window was seen afterwards, and the cause was not confirmed.
- **Not checked:** whether the longer wait of about 15 seconds is enough when the room window really appears late, and behavior in 1:1 and group rooms and in the usual data folder.

</details>

## v1.13.0 (2026-12-29, pre-release published)

<details>
<summary>Show details</summary>

This is the version after `v1.12.0`. It was published as a pre-release on 2026-12-29. The kit version shown on screen is `카카오톡 키트 1.13.0`. There are 1826 declared automated tests. It was checked only with temporary folders and fake chats.

- **A notice before AI reading is turned on:** `rooms set <방> aiRead on --human` and the numbered menu first show `이 대화는 쓰는 AI 회사의 서버로 전달됩니다.` (this chat is sent to the servers of the AI company you use). `kakao help rooms set` says that turning it on changes the read permission and that the chat may be sent later, when an AI reads it.
- **A guide for asking about saved chats:** the common skill now lists the steps an AI follows for requests such as `이번 주 약속만 정리해 줘` (sum up only this week's appointments) or `내가 답장 안 한 것만` (only what I have not answered). It quotes only as much as the answer needs, briefly.
- **Limits:** the AI sees only the saved chat (not later messages, phone calls or meetings). `--since` leaves out messages that have no time. The kit cannot control how the AI service keeps the chat. It cannot stop an AI that can use a shell from opening the saved files itself.
- **Good to know:** if you ask about several rooms at once, the answer may stop partway with no list. In a non-interactive run of Claude Code (one question in, one answer out) on fake chats, questions about 1 and 2 rooms passed, but in the last version a question about 6 rooms at once ended 2 times out of 5 after only saying `정리하고 있습니다` (it is sorting them out). If that happens, say `계속` (continue) or ask about one room at a time. Whether `계속` really picks up the answer has not been checked.
- **Not checked:** how often this happens in the interactive screen (a back-and-forth chat), and the answers in Codex and AGY.

</details>

## v1.12.0 (2026-12-29, pre-release published)

<details>
<summary>Show details</summary>

This is the version after `v1.11.8`. It was published as a pre-release on 2026-12-29. The kit version shown on screen is `카카오톡 키트 1.12.0`. There are 1804 declared automated tests. It was checked only with temporary folders, synthetic data and fake parts. A file saved by the real KakaoTalk and dragging a file into the console window were not checked.

- **Import from menu item `8`:** `저장해 둔 대화 파일 가져오기` (import a saved chat file) was added at the top of `[자주 쓰는 일]` on the main screen. The other numbers are unchanged. You pick a room by number and drag in the saved txt or paste its path, and the menu calls `kakao import`. A person types the confirmation word `가져오기`.
- **When there is no room to pick:** with no registered room, the menu points to `5` → `2` (add a room). With rooms that cannot be picked, it asks you to check the registration with `5` → `1` (list rooms). `4` (change permissions) cannot change the read permission.
- **Guide facts corrected:** wrong sentences about what was really checked and about command status were fixed to match the records. The kit behaves the same.

</details>

## v1.11.8 (2026-12-27, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.11.7`. It was published as a pre-release on 2026-12-27. The kit version shown on screen is `카카오톡 키트 1.11.8`. There are 1783 declared automated tests. It was checked only with temporary folders and fake parts, not on real KakaoTalk.

- **A moved data folder is reported before consent:** if the folder that `KAKAO_KIT_HOME` points to is missing or is a file, or its drive cannot be seen now, `rooms list`, `home check`, the consent-required stop and `consent --human` (before the notice) say so. Nothing is created and the way you consent is unchanged. When it cannot be told (access denied or a path that is too long), the kit does not say the folder is missing. For an alias drive (`subst`, for example), a network drive, a network folder, a relative path or a folder below a link, the kit does not check whether it is there and gives no folder warning. No warning does not mean the folder exists.
- **`home check` verdicts and wording:** a folder that holds only `logs` or `manifest.json` no longer counts as kit data. The temporary settings copy `config.json.tmp` does count (nothing is restored automatically). The send record line says that nothing was saved as a test. The `--json` field names are unchanged.
- **When KakaoTalk is not there:** `status` shows the official download page instead of `다음: kakao update`.
- **Guide:** what to do when you move folders or change PCs is collected in the "When this happens → do this" table of the README.

</details>

## v1.11.7 (2026-12-27, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.11.6`. It was published as a pre-release on 2026-12-27. The kit version shown on screen is `카카오톡 키트 1.11.7`. There are 1762 declared automated tests. It was checked only with temporary folders, test links and fake parts, not on real KakaoTalk.

- **Nothing is sent when the send records are a link:** before, if the `state` folder was a junction (a link that leads to another folder), the protection against duplicate sends and the unresolved marks could be lost. Now a link at the `state` folder or its record files refuses the send with `send.storeLinked`, and a failed check refuses it with `send.storeUnverified`, before anything is sent (exit code 3). Previews do the same.
- **Nothing is sent when the data folder is not a full path:** if `KAKAO_KIT_HOME` is not a full path that starts with a drive letter (a relative path, for example), the settings and the send records could point to different places. Then `send` (previews and `send resolve` too) refuses with `send.storeUnverified` and no work record is written. Up to 1.11.6 such a send went through, so a PC that used a relative path should write the full path of the folder where its data is now.
- **Linked work records are left alone:** before, if the `logs` folder was a link, the `kakao.log` files beyond it could be deleted, renamed or appended to. Now, when there is a link or it cannot be checked, nothing is written, moved or deleted, a warning is given and the command goes on. The part that builds the error report does not copy those records either.
- **`home check` tells you too:** there is one more line saying whether the send record location can be used. `sendPathOk` of `--json` is `true`, `false` or `null`. It does not look at `logs`.
- **More setups may now be blocked:** on a PC that moved `state` or `logs` with a link, or that uses an alias drive (such as `subst`) or a network drive for the data folder, sending may stop and work records may not be kept. Instead of a link, set `KAKAO_KIT_HOME` to the real folder (your current data must be in that folder for the history to carry over). The kit does not delete or move the link or the target files.
- **Remaining limits:** `export` does not currently block a link hidden behind an alias drive (`subst`). Another program swapping things right after the check, and hard links, cannot be prevented. Links at `config.json` and `manifest.json` are outside this change.

</details>

## v1.11.6 (2026-12-27, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.11.5`, published as a pre-release on 2026-12-27 (tag `v1.11.6` = commit `f95773e54acf9c8ed43c13ae3c735751130b4249`). The kit version shown on screen is `카카오톡 키트 1.11.6`. There are 1745 declared automated tests. It was checked only with temporary folders, test links and fake parts, not on real KakaoTalk.

- **A linked temporary save folder is neither written to nor cleaned:** before, if the `verify` folder inside the data folder was a junction (a link that leads to another folder), the temporary file holding chat content was written beyond it, and the cleanup of leftover files could delete there. Now the kit stops (exit code 3) when there is a junction or symbolic link on the way or at the file place, or when that cannot be checked. It checks again right before pressing Enter to save and before reading or deleting the file.
- **Nothing that already exists is overwritten:** if a file or folder already sits at the temporary file name, it is neither overwritten nor deleted, and the kit stops. When the kit stops before pressing Enter to save, it keeps the file at that name and tells you. However, when the next `export` starts, files in the `verify` folder named `v` + 12 base-16 digits + `.txt` that carry the KakaoTalk chat export header (room title and saved-date lines) are treated as chat files left by an earlier run and are deleted. A file you put there yourself is deleted too if its name and header match. Do not keep files of your own in the verify folder.
- **The check export of sending works the same way:** if it is blocked before sending, the text is not typed, but the attempt is already recorded, so the room keeps an unresolved mark. If it is blocked after sending, the result is unknown (exit code 2) and nothing is sent again.
- **`home check` tells you too:** `exportPathOk` is `false` when the way to the data folder, `exports` or `verify` is a link, and `null` when it cannot be checked. `true` does not guarantee the state of the per-room files or that an export will succeed.
- **Unchanged, and remaining limits:** a linked `logs` or `state` folder is not handled this time. Another program swapping things right after the check cannot be prevented. The check export of `send` does not separately block a data folder at a network address (as before).

</details>

## v1.11.5 (2026-12-26, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.11.4`, published as a pre-release on 2026-12-26 (tag `v1.11.5` = commit `89d234a9e361959ea8e18e715fae34752b63f38f`). The kit version shown on screen is `카카오톡 키트 1.11.5`. There are 1727 declared automated tests. The automated tests used fake and test windows. After publishing, on 2026-12-26, an AI tool, using the `kakao export` command (`kakao.cmd`) of the installed 1.11.5, saved a test room on the real KakaoTalk successfully 1 time. No small window appeared with the save window, so the waiting for the small window has still not been checked on the real KakaoTalk.

- **Saving goes on once the small window is gone:** when a small KakaoTalk window (and its shadow) appeared together with the save window during `kakao export`, the run used to stop at once. Now it says `카카오톡의 작은 창이 함께 떠서 사라지기를 최대 30초 기다립니다. 컴퓨터를 만지지 마세요.` (waiting up to 30 seconds, do not touch the computer), waits with no key and no click, checks again and goes on saving. The kit neither clicks nor closes that window.
- **It waits only when everything matches:** besides the save window there are exactly 2 new windows, an untitled small one (about 310x130, scaled with the screen) and its shadow, at the lower right of the primary monitor, from the same KakaoTalk, with the save window in front. If anything differs or cannot be read, it stops as before. The window size comes from 1 real measurement, so a different size is not waited for.
- **The stop reason is logged:** `notice-timeout` (still there after 30 seconds), `notice-changed` (the windows changed, more appeared, or they could not be read), `notice-front-changed` (another window came to the front), `notice-recheck` (after it went away the windows differ from before). The exit code is 2 and the `code` in `--json` stays `export.stopped`. The log holds no window title or room name.
- **Unchanged, and not checked:** the check export of `kakao send` does not wait. What that small window is has not been identified.

</details>

## v1.11.4 (2026-12-24, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.11.3`, published as a pre-release on 2026-12-24 (tag `v1.11.4` = commit `5b78ca8394b4c3446609e581949108a883b4f701`). The kit version shown on screen is `카카오톡 키트 1.11.4`. There are 1694 declared automated tests. It was checked only with temporary folders, test links and made-up data, not on the real KakaoTalk or on a real user data folder.

- **No chat is kept when there is a link on the way to the keeping place:** before, if a room's keeping folder was a junction (a link that leads to another folder), `kakao export` saved the chat on the other side of it. Now it stops (exit code 3) when there is a junction or symbolic link on the way to the data folder, at the room folder, or at the places of `latest.txt` and the snapshots inside it, and also when it cannot check. It checks first before it touches KakaoTalk, and again when saving.
- **If you moved the data folder with a link:** if there is even one link on the way to the data folder (for example, a PC where the user folder was moved to another drive and a junction left in its place), `export` is now refused. Set `KAKAO_KIT_HOME` to the path of the real folder. Your current data must be in that folder for consent, allowed rooms and send records to carry over.
- **Temporary file names and notice:** the temporary file used while keeping is a new `kitexport-*.tmp` on every call. Nothing is written over an existing file. It can remain if the process is force-stopped while writing, and it can contain chat text. `uninstall` does not delete it and only tells how many there are (`exportTempFiles` with `--json`). That count covers only files inside room folders that uniquely match a healthy `manifest.json` (0 when the list is missing or damaged). Temporary files of versions up to 1.11.3 (`latest.txt.tmp`, `snapshot-….txt.tmp`, `imported.txt.*.tmp`) are not in that count, so check for them yourself.
- **The removal list is written first:** for a new room folder, the chat is copied only after the kit has read back that the folder is in the list of created things (`manifest.json`). If the list is damaged or read-only and cannot be written, before it kept the chat and only warned; now it stops without keeping it. When the list cannot be written for another reason, the run stops but an empty room folder stays, and the next run treats it as an existing folder and keeps the chat without listing it.
- **Unchanged, and not checked:** what `uninstall` deletes, the sending safeguards and the list of tried KakaoTalk versions are unchanged. Whether the `verify`, `logs` and `state` folders are links is not checked separately, and another program swapping a folder after the check cannot be prevented.

</details>

## v1.11.3 (2026-12-23, pre-release published)

<details>
<summary>Show details</summary>

This is the fix after `v1.11.2`, published as a pre-release on 2026-12-23 (tag `v1.11.3` = commit `f50483ba7d1bb467d26fffb0411269a2adfe8aa5`). The kit version shown on screen is `카카오톡 키트 1.11.3`. There are 1663 declared automated tests. It has not been checked on the real KakaoTalk.

- **The new-window warning is reworded:** this warning appears when the kit cleans up the windows at the end of an export, after the save procedure has been attempted (whether the export succeeds or stops partway). The same text is used when there is a window not seen before and when the save dialog is still there after the kit asked it to close. The old wording read as if the window were still there, and it did not fit the case where only the save dialog was left. It now says `내보내기를 정리할 때 알 수 없는 새 카카오톡 창이나 남은 저장창이 보였습니다. 키트는 정체를 모르는 창은 닫지 않습니다. 지금도 남아 있으면 내용을 확인하고 직접 닫아 주세요. 보이지 않으면 그 창은 따로 처리하지 않아도 됩니다.` (while cleaning up after the export, an unknown new KakaoTalk window or a save dialog that was still there was seen; the kit does not close a window of unknown identity; if it is still there, check it and close it yourself; if you do not see it, there is nothing to do for it).
- **What the window was is not confirmed:** in real use, 1 time, no new window remained 2 seconds after this warning. What that window was has not been confirmed (that it may be a save-complete notice is a guess).
- How windows are handled is unchanged. The kit does not press or close a window of unknown identity, and the `stray-window` record in `kakao.log`, the exit codes and the `--json` fields are unchanged. The same warning still also appears when the save dialog did not close.

</details>

## v1.11.2 (2026-12-23, pre-release published)

<details>
<summary>Show details</summary>

These are the fixes after `v1.11.1`, published as a pre-release on 2026-12-23 (tag `v1.11.2` = commit `2d83efcdcf8e865568b4bdcbeba0e5fa046b9f31`). The kit version shown on screen is `카카오톡 키트 1.11.2`. There are 1663 declared automated tests. They were checked only with a fake clipboard seam, not on the real clipboard or on the real KakaoTalk.

- **You are told when extra formats may not be restored:** after borrowing the clipboard the kit puts back only the letters, so extra formats besides text in what you had copied (formatting, table data, app-specific data and so on) may not be restored. If there were such formats before the job and the letters were put back, it says `복사해 둔 내용의 글 외 추가 형식은 되살리지 못할 수 있습니다.` (extra formats besides text may not be restored), on screen and in `warnings` of `--json`. It also tells you when it could not check whether there were any. Check the result to see whether the job itself succeeded. It does not bring those formats back.
- **Only format names are checked:** for this notice the kit reads only the list of format names on the clipboard; it neither reads nor records their content. Any name not on its plain-text list counts as an extra format. The names are checked just before the text is saved, so if you copy something new in that short gap, the notice may not match it.

</details>

## v1.11.1 (2026-12-23, pre-release published)

<details>
<summary>Show details</summary>

These are the fixes after `v1.11.0`, published as a pre-release on 2026-12-23 (tag `v1.11.1` = commit `53a35e6293124fe90e13d5ccdfb23a2861c31a8e`). The kit version shown on screen is `카카오톡 키트 1.11.1`. There are 1650 declared automated tests. Why a room window did not open has not been confirmed. The likely cause is the tab: on the real screen on 2026-12-23, searching on the chat tab did not show the open chat room, and 1 save succeeded on the open-chat tab. Which tab was selected when the room window did not open was not recorded. This version only adds a record to help find the cause and guidance; it cannot tell the tabs apart or switch them. The new guidance and record have not been checked on the real KakaoTalk.

- **More guidance when a room window does not open:** check that the tab matches the room (the open-chat tab for an open chat room), check that KakaoTalk search shows the room name as it is, quit KakaoTalk completely and start it again, and keep room windows you opened yourself closed when saving. A stop while sending uses only a fixed sentence that does not suggest trying again. The guidance for an unconfirmed main window screen now says the chat or open-chat tab instead of only the chat tab.
- **Clue words in the log:** `kakao.log` now adds `screen` (the screen read just before the first key: `chat-list` or `chat-search`), `untitled` (number of new windows without a title) and `frontWait` (whether the kit had waited for a click on KakaoTalk: `yes` or `no`) after `reason=room.openTimeout`. These hold only fixed words and numbers: no room name, window title, search box text or chat. KakaoTalk is not read again to build them. The room name column that log lines already had in person mode is a different column from these words and is unchanged (`-` with `--json`).
- Exit codes, `--json` fields, safety checks, the steps for opening a room and the clipboard behaviour are unchanged.

</details>

## v1.11.0 (2026-12-23, pre-release published)

<details>
<summary>Show details</summary>

These are the changes after `v1.10.29`, published as a pre-release on 2026-12-23 (tag `v1.11.0` = commit `503e340ad85c522c1a1ddc6434eb50a3acfeb559`). The kit version shown on screen is `카카오톡 키트 1.11.0`. There are 1644 declared automated tests. They have not been checked on the real KakaoTalk.

- **Behaviour change:** without `--last`, `read` now shows only the newest 100 messages (also when only `--since` is given). When only part is shown, it tells you how many messages match; put that number in `--last N` to see them all.
- `read` and `search` look not at the KakaoTalk screen but at a kept copy (either the automatic copy or the imported file). With the result they now show the time it was saved, the number of messages in the kept copy, the number shown, and whether the result was cut.
- A copy saved more than 24 hours ago gets a warning that it is old, and a copy with no save time gets a warning that this is unknown. The save time is read only from the file header and is never guessed.
- When the save time is later than the current time of the PC, age is not judged and a warning says so. The time in the file has no time zone, so it is compared as local time of this PC.
- The copy information that `search` reports carries no room names.
- `--json` only gains new fields (`read`: `savedAt`, `storedCount`, `total`, `returnedCount`, `truncated`, `stale` / `search`: `savedAt`, `storedCount`, `returnedCount`, `stale`, `snapshots`). Existing fields and exit codes are unchanged.
- **New command `kakao import <방> --file <파일> --human`:** imports a txt file saved by hand with "export chat" in PC KakaoTalk (the two placeholders are the room and the file). Only a person can run it and must type `가져오기` to keep the file. Only allowed rooms with reading on; KakaoTalk may be closed.
- The original file is only read and the automatic copy is left as it is. There is one `imported.txt` per room, When both exist, `read` and `search` use the imported file only if its save time is known and later than that of the automatic copy. Otherwise (equal, or either time unknown) they use the automatic copy.
- Files with no messages, files over 20MB, files of another room, files whose save time is more than 10 minutes in the future and the like are refused.
- The screen gains a source line and `--json` gains `source` (`auto`/`imported`).
- A file saved earlier than the one already imported is refused, and a kept file whose save time cannot be checked is not overwritten. An `import` log line has no room name, file path or chat text. If an import is killed partway, a `.tmp` file may stay in the room folder.
- Good to know: a notice other than join, leave or invite before the first message may get the file refused, and a file of about 19MB can use up to about 1GB of memory (measured with made-up data).
- It has not been checked with a file saved by the real KakaoTalk; it was tested only with made-up data.
- A send that stays unconfirmed in a reopened room can now carry a note that 1 matching new message is visible (`--json`: `data.unconfirmedEvidence`). It is not a confirmation. The judgement, exit code 2, the unconfirmed mark and not sending again are unchanged. It has not been checked on the real KakaoTalk.
- `kakao search` gains conditions for the sender (`--sender`) and the period (`--since 7d|12h`). Example: `kakao search 회의 --sender 민수 --since 7d` (a made-up example). A search word is still required, and with a period, messages with an unknown time are left out.
- The unused on-screen text reading (OCR) code and its messages have been removed. How you use the kit does not change.

</details>

## v1.10.29 (2026-12-21, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.28` (published as a pre-release on 2026-12-21) and was published as a pre-release on 2026-12-21 (tag `v1.10.29` = commit `20df1b1f990ebfc8e5e122a6cb4ac624f1cf9524`). The version shown on screen is `카카오톡 키트 1.10.29`. At the tag, the declared automated tests number 1634 (`CompileHint.Tests.ps1` grew from 17 to 31, and 2 guide checks were added, so `Readme.Tests.ps1` grew from 57 to 59). Sending to the real KakaoTalk has still not been checked.

**Added 2026-12-22:** after publication, the AI ran `kakao send` 1 time with the user's approval, and the user checked on their screen and reported that 1 message arrived and the input box was empty (1 PC, KakaoTalk 26.11.0.5380). Separately from that, the kit could not judge it as confirmed (exit code 2), and the user released it with `send resolve`.

### What is in this number
- **A precise notice only when it is certain that it stopped before trying to send:** when `send` stops while preparing the send parts (exit code 3), the same sentence (`error.unexpectedBeforeAttempt`) appears on the screen for people and in `error` of `--json` (the sentence string). It starts with `이번 명령은 보내기를 시도하기 전에 멈췄습니다.` and says that this command sent nothing and that messages sent earlier may stay as they were, whatever this notice says. It is used only when all five hold: the command is `send` (not `send resolve`), the part-preparation failure mark is present, this call was loading the send parts, there is no after-attempt mark (`kitAfterAttempt`), and with `--json` the `stage` is `beforeAttempt`. A top-level failure of `send` in which any one is not so, or cannot be checked, keeps the existing sentence `error.unexpected`. Help, `--version`, the menu, commands other than `send`, and failures after the send was already tried are outside this new sentence and use their own separate notices. The exit code 3, `code`, `retry`, `stage`, `next` and the log are the same.
- **The root `README.html` and `README.en.html` are deleted:** the file tree of tag `v1.10.28` contains these two files. The guide sources `README.md` and `README.en.md` have no content change because of this deletion. The 36 chapter html files under `docs\guide` (18 each for Korean and English) are kept and `tools\Build-Readme.ps1` still makes them.
- **No safety rule changed:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values and the send lock are the same, and there is no new command, confirmation word or JSON value.

</details>

## v1.10.28 (2026-12-21, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.27` (published as a pre-release on 2026-12-20) and was published as a pre-release on 2026-12-21 (tag `v1.10.28` = commit `090b548ab06e55e64c850a05042827b9a4afbfbe`). The kit version shown on screen is `카카오톡 키트 1.10.28`. At the tag, the declared automated tests number 1618 (`CompileHint.Tests.ps1` adds 17 new ones, and `SendUnresolved.Tests.ps1` grew by 1, from 37 to 38). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Where you are told to check TEMP when a program part cannot be built:** the kit builds the small program parts it needs in 5 places (made with `Add-Type`). When an ordinary command stops because of this (exit code 3), the `다음:` line for people and `next` of `--json` carry a hint (`error.compileHint`): the usual cause is a temporary folder (TEMP) this window cannot use, so set TEMP and TMP to your user temporary folder and run again. `kakao home check`, when it cannot tell the location because the location-check part could not be built, ends with exit code 0 and shows the same sentence (`home.advice.compile`) as its advice (when data already exists, the "leave it as it is" advice comes first). `code`, `retry` and `stage` are the same.
- **The log keeps only the type and a stage word:** one of `Win32`, `HomeCheck`, `SendCommand` or `UninstallRun`, plus the type; no room name, text or path is written.
- **18 tests were added:** 17 in `CompileHint.Tests.ps1` (4 helper, 5 top-level in a new process, 5 `home check`, 3 whole-folder) and 1 in `SendUnresolved.Tests.ps1`.
- **Where no hint appears:** if the output-check part at the end of a send (`SendCommand`) cannot be built, the send output and exit code stay the same and there is no hint; the kit treats it as not knowing whether the result left the window and only keeps the unresolved mark. If the path-check part of the uninstall flow (`UninstallRun`) cannot be built, it ends with the existing handling and shows no hint.
- **Inconvenience for you:** the hint does not change TEMP for you.
- **No safety rule changed:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values, the `retry` values and the send lock are the same, and there is no new command, confirmation word or JSON value.
- **Limit:** tested only with fake parts and temporary folders; it was never run on a PC whose TEMP is really unusable.

</details>

## v1.10.27 (2026-12-20, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.26` (published as a pre-release on 2026-12-20) and was published as a pre-release on 2026-12-20 (tag `v1.10.27` = commit `729ac90e93ccb617c6adff25781889474f673e59`). The kit version shown on screen is `카카오톡 키트 1.10.27`. At the tag, the declared automated tests number 1598 (`PathRegistry.Tests.ps1` grew by 1, from 142 to 143). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **The wording of the desktop shortcut note is easier now:** the one line (`path.shortcut.manual`) at the end of the `kakao path add` output after a successful registration now tells you in order to right-click `2_메뉴열기.bat` in the kit folder and then, in the send menu, choose the desktop (create shortcut) item. When the line is shown and when it is not, and the fact that the kit does not make the shortcut for you, are the same.
- **1 test was added:** it checks that the note appears as the one fixed sentence, exactly once, on a successful output, and not when you cancel.
- **Inconvenience for you:** if you want a shortcut, you have to make it yourself as the line says. If `보내기` does not show directly in the right-click menu, you may have to click `추가 옵션 표시` first (this is how Windows 11 usually looks; it was not checked on this PC's real Korean screen).
- **No safety rule changed:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values, the `retry` values and the send lock are the same, and there is no new command, confirmation word or JSON value.
- **Limit:** tested only with test-only fake registry keys; it was never run against this PC's real PATH or the real Korean right-click menu.

</details>

## v1.10.26 (2026-12-20, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.25` (published as a pre-release on 2026-12-20) and was published as a pre-release on 2026-12-20 (tag `v1.10.26` = commit `a8a5ef2f65cd6896286ef848fe23edf17a7145ea`). The kit version shown on screen is `카카오톡 키트 1.10.26`. At the tag, the declared automated tests numbered 1590 (`PathRegistry.Tests.ps1` 140, `Bootstrap.Tests.ps1` 62). After that, a follow-up that changed only tests brought the declared automated tests to 1597 (`PathRegistry.Tests.ps1` 142, `Cli.Tests.ps1` 34). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **A note on how to make a desktop shortcut yourself was added to the success screen of a registration:** it shows one line (`path.shortcut.manual`) when a first registration succeeds, when a registration from another folder is carried over, and when a carry-over is finished. `1_처음한번_등록.bat` just shows that output and has no note line of its own. The kit does not touch the desktop or the Start menu and does not make a shortcut for you. The line is not shown when the kit is already registered, when you cancel, on removal or on the status screen.
- **Inconvenience for you:** if you want a shortcut, you have to make it yourself as the line says.
- **No safety rule changed:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values and the `retry` values are the same, and there is no new command, confirmation word or JSON value.
- **Limit:** tested only with test-only fake registry keys; it was never run against this PC's real PATH.

</details>

## v1.10.25 (2026-12-20, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.24` (published as a pre-release on 2026-12-20) and was published as a pre-release on 2026-12-20 (tag `v1.10.25` = commit `14329ed7fc16718e6479ce3578132e98e4318a2f`). The kit version shown on screen is `카카오톡 키트 1.10.25`. The declared automated tests number 1581 (`PathRegistry.Tests.ps1` grew by 64, from 68 to 132). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Carrying the old registration over after an update:** if an update changed the kit folder and PATH still holds the old folder, open the `1_처음한번_등록.bat` of the new folder once (or `path add --human`) and type `등록`, and the one kit line in PATH is carried over to the new folder. You do not have to remove it first with the `3_등록취소.bat` of the old folder. Other PATH entries are not changed, and the kit does not move, delete or download any folder.
- **The old folder leaves PATH:** once carried over, the kit in the old folder no longer opens as `kakao` through PATH. Deleting the old folder is up to a person.
- **Order:** it first writes the `변경 예정` mark, then changes PATH, reads it again to confirm, and then finalizes the record. Only the one old entry is replaced, and the order and type of the other entries stay.
- **If it stopped halfway:** a `변경 예정` mark may stay, and meanwhile `path status` shows the `path.state.pending` text. If you open `1_처음한번_등록.bat` again in the new folder, it starts over, or, if PATH already has the new value, finishes only the record without writing PATH, or otherwise stops and tells you why.
- **Clearing only the mark:** if the mark is still there, `path remove --human` (or `3_등록취소.bat`) leaves PATH and the registration record as they are and clears only the mark. A separate question (`해제`) comes, and since this is not removing the registration the exit code is 1. If PATH already has the new value, it does not clear the mark and tells you to finish with the `1_처음한번_등록.bat` of the new folder.
- **If it cannot carry over, nothing is new:** if the old line is missing, appears more than once or cannot be confirmed as a line the kit added, nothing is changed and the `path.state.stale.manual` text shows how to remove it by hand.
- **Inconvenience for you:** after carrying it over, the kit in the old folder no longer opens through PATH, and if it stops halfway a mark may stay so that you have to open it once more in the new folder.
- **No safety rule changed:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values and the `retry` values are the same, and carrying over also happens only after the same confirmation by a person. There is no new state name, JSON value, command or confirmation word.
- **Limit:** tested only with test-only fake registry keys; it was never run against this PC's real PATH.

</details>

## v1.10.24 (2026-12-20, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.23` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-20 (tag `v1.10.24` = commit `6867ef519048a614b3a4a1b43120dcac550ad451`). The kit version shown on screen is `카카오톡 키트 1.10.24`. The declared automated tests number 1517 (the clipboard tests `Clip.Tests.ps1` grew by 17, from 10 to 27, and the new test file `TestAll.Tests.ps1` adds 8). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **The product behaves the same:** the screens a person reads, the `--json` results, the exit codes and the sending flow are all the same.
- **Clipboard calls in one place:** the 8 Windows clipboard calls that `Clip.ps1` uses were gathered into one thin seam. Each call only passes the values on; the retrying, waiting, exception handling and decisions are as before. The product always uses the real seam.
- **Fake clipboard tests:** only in tests, that seam is replaced by a fake one, so keeping, restoring, retrying and the failure notices are checked without touching the real clipboard. A check over all of the source also confirms that this is the only place where the product touches the clipboard.
- **Skip warning:** when tests were skipped, `Test-All.ps1` now shows one more line `경고: 건너뜀 N: 통과로 세지 않음` ("warning: N skipped, not counted as passed"), with the reason added when only clipboard tests were skipped. With 0 skipped the output is the same as before, and the exit code never changes. The new file is `tools\Get-KitSkipWarning.ps1`.
- **Inconvenience for you:** none.
- **No safety change:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values, the exit codes and the `retry` values are the same.

</details>

## v1.10.23 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.22` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.23` = commit `d8b07533be05b73e67a000c8a0e0297c92b7e3ec`). The kit version shown on screen is `카카오톡 키트 1.10.23`. The declared automated tests number 1492 (1 was added to the error guidance test file `ErrorUx.Tests.ps1`). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **No text a person reads changed:** the text of no command or menu screen changed, and the `--json` results and the exit codes are the same.
- **3 unused messages removed:** 3 title messages of the number menu that nothing called (`카카오톡 키트 번호 메뉴`, `더 보기`, `내 방 관리`) were removed from the message list. Nothing on screen is affected.
- **1 test added:** when the kit folder is not on the PATH, it checks that no `kakao <명령>` form that follows the PATH is left in the guidance a person reads (every message and the screens of real new processes; the only intended exceptions are the help title and the notice right after registration).
- **Documents corrected:** Chapter 7 now describes the number menu as it really is (the main screen and More have 4 groups, Manage rooms has 3 groups, item `0` has no description). Chapter 18 adds the test of the path inside the menu to the menu test description.
- **Inconvenience for you:** nothing changes for end users.
- **No safety change:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values, the exit codes and the `retry` values are the same. In the code (`src`) only 3 unused message lines and the kit version number changed.

</details>

## v1.10.22 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.21` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.22` = commit `7002967aa57a41fff0d3a46d011553cdde3f8082`). The kit version shown on screen is `카카오톡 키트 1.10.22`. The declared automated tests stay at 1491 (1 test in the error guidance test file `ErrorUx.Tests.ps1` was changed). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **The next line of the menu notice:** when the menu cannot be used because the output is redirected (exit code 7), the `다음:` ("next") line under the notice is now always `다음: .\kakao.cmd help`, whether or not the kit is on the PATH (the global registration). Before, it showed `kakao help` when the kit was on the PATH, which did not match the `.\kakao.cmd menu` that the notice itself tells you to type.
- **Inconvenience for you:** even when the kit is on the PATH, this line is written with `.\kakao.cmd`, so it runs as written only in the kit folder. In another folder you have to change it to `kakao help` yourself.
- **No safety change:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values, the exit code (7) and the `retry` values are the same. In the code (`src`) only these two next lines, the small helper function that builds their text, and the kit version number changed.
- **Tests:** the number is unchanged. 1 menu redirected-output test was changed to run with the kit on the PATH (a plain entry, an entry with spaces and quotes) and not on it, and to compare whole lines: the screen has only one notice line and one next line, the next line is exactly `다음: .\kakao.cmd help`, and the `다음: kakao ` form never appears.

</details>

## v1.10.21 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.20` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.21` = commit `02bb1860e69003c186ec3715495bdf60cc9a88d3`). The kit version shown on screen is `카카오톡 키트 1.10.21`. The declared automated tests number 1491 (1 send test was added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **The next line of the draft-free notice:** when an AI cannot send because a room is not marked as a room where no unfinished message is left (`send.draftUnknown`), the `다음:` ("next") line on the screen a person reads is now always `다음: .\kakao.cmd rooms list`, whether or not the kit is on the PATH (the global registration). Before, it showed `kakao rooms list` when the kit was on the PATH, which did not match the `.\kakao.cmd rooms set ...` line of the same notice.
- **`--json` is unchanged:** the `next` of the `--json` result is not changed, so it is `kakao rooms list` when the kit is on the PATH and `.\kakao.cmd rooms list` when it is not. The `code` (`permission.denied`), `retry` (`same`), `needsHuman` (`human`) and the exit code (6) are the same.
- **Inconvenience for you:** even when the kit is on the PATH, this line is written with `.\kakao.cmd`, so it runs as written only in the kit folder. In another folder you have to change it to `kakao rooms list` yourself.
- **No safety change:** the consent guard, the confirmation words, `--human` keyboard input, the allowed keys, send approval and its verdict, the protected values, the exit codes and the `retry` values are the same. In the code (`src`) only this one next line and the kit version number changed.
- **Tests:** 1 was added (with the kit on the PATH and not, for the screen a person reads and for `--json`: nothing is sent, the screen has 3 lines or fewer with exactly one next line and no `다음: kakao ` form, and the `next` of `--json` is unchanged).

</details>

## v1.10.20 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.19` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.20` = commit `c56158e263c732d26b0d34ecc3a1b0060322f4c0`). The kit version shown on screen is `카카오톡 키트 1.10.20`. The declared automated tests number 1490 (14 tests in the new error-guidance test file `ErrorUx.Tests.ps1`, 5 send tests and 1 menu test were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **An AI can tell the stops that a person must clear:** in the `--json` result of 5 stops, `needsHuman` is now `human`: no permission for a room (`room.notAllowed`), a room not marked as draft-free (`send.draftUnknown`), the send lock (`error.sendLocked`), KakaoTalk not ready (`send.notReady`) and an unverified AI export (`export.unverifiedAi`). The `retry` value and the exit code are unchanged, and `retryable` is `false` because a person is needed. Now only 4 stops can have `retryable` as `true`: `error.roomNotFound`, `guard.locked`, `send.lockNotHeld` and `send.tooSoon`.
- **The next step of a usage error:** when `read`, `search` or `rooms` is written wrongly with `--json`, both `error` and `next` point to the help of that command, such as `.\kakao.cmd help read` (run it in the kit folder). The same holds when `--json` is put before the command or written twice. The typed text is not repeated, and an unknown command still gets the common help guidance.
- **A wrongly shaped `--json` is answered in JSON too:** a wrongly shaped `--json` on `home`, `menu`, `path` or `rooms` is answered with a JSON usage error (exit code 1) instead of text for people. `menu` has no `--json`, so `menu --json` is the same. `rooms add`, `rooms remove` and `rooms set` still give exit code 7.
- **Easier messages:** the menu notice for redirected output tells you to open `2_메뉴열기.bat` or type `.\kakao.cmd menu` yourself. The notice for a wrong numbered-menu input does not repeat what you typed and tells you the accepted shape for the input that was wrong (room name, search word, room type, permission, or on and off). The notice for failed on-screen text reading does not guess the cause or the room and asks you to check the KakaoTalk screen yourself. The notice for an AI that cannot send because the room is not marked draft-free says that only a person who has decided to keep leaving no unfinished message in that room turns on `noDraft`, in the kit folder.
- **Inconvenience for you:** when an AI stops because of a room permission, the draft-free mark, the send lock or KakaoTalk not being ready, it hands over to a person instead of trying again by itself, so a person may have to check more often. The `next` of a usage error runs as written only inside the kit folder.
- **No safety change:** the consent guard, the confirmation words, `--human` keyboard-only input, the allowed keys, send approval and its verdict, the protected values, the exit codes and the `retry` values are unchanged. The only changes in the code (`src`) are the `needsHuman` column of the error table, the help guidance of usage errors, the handling of a wrongly shaped `--json`, 4 display messages and the kit version number.
- **Tests:** 20 were added (the envelope of every error key equals the table, usage errors in a new real `kakao.cmd` process with the kit on PATH and not on PATH, a wrongly shaped `--json`, `needsHuman` of the 5 stops a person must clear, the guidance before and after saving in the real send path, and no echo of a wrong menu input).

</details>

## v1.10.19 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.18` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.19` = commit `79830c84ca23e2a8b60d326067c13f8ad5beee8c`). The kit version shown on screen is `카카오톡 키트 1.10.19`. The declared automated tests number 1470 (7 numbered-menu tests were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **4 groups:** the first screen of the numbered menu is split into the 4 groups `[자주 쓰는 일]`, `[설정·점검]`, `[조심해서 쓰는 일]` and `[그 밖]`. The More and Manage rooms screens also show group titles.
- **One-line descriptions and the current place:** each item has a one-line description, and the top of every screen always shows where you are and what `0` does. The English command names in brackets were removed from the screen; look up command names in the help.
- **Numbers, functions and confirmation steps are unchanged:** the link between numbers and functions, the one-key `choice` selection, the `변경` and `--human` confirmation steps and the number of inputs did not change. The `[사람 확인 필요]` mark appears only on items that really have a confirmation step.
- **Easier to read:** items are told apart by text alone, with no colour or box characters, and every line is at most 78 columns, with the column where descriptions start aligned on each screen (a Hangul character counts as 2).
- **Send guidance:** the guidance is split into 2 lines, and both commands start with `.\kakao.cmd` whether or not global registration was done, with a note to run them in the kit folder. The menu still sends nothing and does not ask for a room or a message.
- **Inconvenience for you:** the first screen grows from 10 lines to 16 and item `1` (send guidance) now appears in the `[조심해서 쓰는 일]` group instead of at the top. Changing the numbers would break habits, so they stay, and the group titles and number text help you find your way. The number of inputs and the confirmation steps did not grow.
- **No safety change:** the consent guard, the confirmation words, `--human` keyboard-only input, the allowed keys, send approval and its verdict, and the protected values are unchanged. The only changes in the code (`src`) are building the menu screens, the display messages, a fixed table for aligning the description column, one send-guidance line (`menu.sendHint2`) and the kit version number.
- **Tests:** 7 were added (each number shown exactly once, the aligned column where descriptions start, display order kept apart from key order, confirmation marks matching confirmation steps, no colour or box characters and at most 78 columns, and the two `.\kakao.cmd` lines of the item 1 send guidance).

</details>

## v1.10.18 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.17` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.18` = commit `fb378711ae9382140e7a1c73c6cb26751eb4458d`). The kit version shown on screen is `카카오톡 키트 1.10.18`. The declared automated tests number 1463 (5 tests for the screens of `1_처음한번_등록.bat` were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Step guide:** `1_처음한번_등록.bat` shows the titles [1/3] check, [2/3] usage consent and [3/3] global registration in that order, and each step says why it is done, what to check afterwards and what to do next.
- **Consent is saved first:** once [2/3] is done, the consent is saved on this PC and stays even if you cancel or cannot finish the [3/3] registration. The screen says so in one line.
- **When registration is not finished:** if [3/3] ends with an exit code other than 0, the guidance the kit printed is left as it is and only one line is added saying that the consent is saved and the registration step is not complete, so check the guidance just above. It does not claim that registration did not happen, does not tell you to run it again, prints no success message, and returns the exit code unchanged.
- **No lookup:** no call that reads the state beforehand was added. The file calls only two commands, `.\kakao.cmd consent --human` and `.\kakao.cmd path add --human`.
- **Inconvenience for you:** the 2 inputs (`동의합니다`, `등록`) stay as they were for safety. The step titles and guidance make the screen a little longer, and you see one more line saying that the consent stays even if you cancel.
- **No safety change:** the questions, the confirmation words, the number of inputs, `--human` keyboard-only input, the consent guard, send approval and its verdict, and the protected values are unchanged. The only change in the code (`src`) is the kit version number.
- **Tests:** 5 were added (the order of the step titles, an exit code other than 0 from the registration, a missing `kakao.cmd`, the fixed shape of the calls in the file, and a direct run with folder names that hold special characters, spaces or Hangul and with different starting folders, checking that the call order and exit code are the same for success, a failed registration and a refused consent).

</details>

## v1.10.17 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.16` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.17` = commit `b7d334e527bad6c9c893bec96f6ff4c133b088fc`). The kit version shown on screen is `카카오톡 키트 1.10.17`. The declared automated tests number 1458 (25 tests for the `kakao` alone screen were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Current state and next steps:** Typing `kakao` alone now shows 6 lines above the getting-started guide (1 line for state and consent, 3 for next steps, 1 for how to check, and 1 blank line). There are 8 screens (4 global registration states times 2 consent values); in every state it points only to `.\kakao.cmd ...` in this kit folder. A command that contains `--human` is shown only as words for a person to type.
- **Read only, limits on what it reads:** It reads only two global registration values and one settings file and writes or creates nothing. There is no timer; the settings file is read only if it is on a fixed, removable or RAM drive of this PC, its path is 200 characters or fewer, and at most 64 KB plus 1 byte are read from the same open file (over 64 KB skips the lookup). The consent counts as not given only when the settings file does not exist or holds no consent record (missing or JSON null); anything else counts as unreadable.
- **Old screen if the lookup fails:** For a network folder, a link, a relative path, a path or file over the limit, an exception while reading or a strange value, it does not guess a state; it leaves the new lines out completely and shows only the old getting-started guide. The exit code stays 0.
- **Inconvenience for you:** In every state you must type `.\kakao.cmd`, which is a little longer than `kakao`, but you are never made to type a wrong command even if you cannot tell whether the global `kakao` of the current shell points to this kit. Before global registration the screen tells you how to register this folder globally with `1_처음한번_등록.bat`.
- **No personal data:** No path, account, room name or consent time appears on the screen.
- **No safety change:** The usage consent guard (exit code 5) and the consent check, the confirmation words, `--human` keyboard-only input, the allowed keys, send approval and its verdict, the protected values, and the output of `help`, `--version` and `--json` are unchanged.
- **Tests:** 25 were added (the 8 screens, reading only, the limits on what it reads and the skipped lookups, the consent guard unchanged, and that every command named is a real command).

</details>

## v1.10.16 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.15` (published as a pre-release on 2026-12-19) and was published as a pre-release on 2026-12-19 (tag `v1.10.16` = commit `01631ae204ff1684886b4f993be9ea28329555a4`). The kit version shown on screen is `카카오톡 키트 1.10.16`. The declared automated tests number 1433 (9 tests for the file-name cleanup were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **File name cleanup:** The double-click files now tell you by name when to use them: `1_처음한번_등록.bat` for the first time (formerly `설치.bat`), `2_메뉴열기.bat` for every day (formerly `시작.bat`), and `3_등록취소.bat` to undo the registration (formerly `되돌리기.bat`). What each one does is unchanged.
- **Old names still work:** Opening the old `설치.bat`, `시작.bat` or `되돌리기.bat` shows a notice that the name changed together with the new name, then opens the new file for you.
- **First-line note:** Each of the three new files starts with one line that says what the file does and when to use it.
- **File names in program texts:** The notices the program shows (`update.guide`, `home.advice.set`, `path.state.notRegistered`, `path.state.stale`, `path.add.cancelled`, `path.remove.cancelled`, `uninstall.pathNote`) now name the new files.
- **Note on undoing the registration:** `3_등록취소.bat` now says first that other PATH entries and your kept chats are not touched, and that if you have not consented yet the consent question comes first and, if you consent, the consent record may be saved first.
- **Table at the top of the README:** a 3-row table first shows which file to open when.
- **No safety change:** The usage consent, the confirmation words for PATH registration and removal, `--human` keyboard-only input, the allowed keys, send approval and its verdict, and the protected values are unchanged. Only file names and notice texts changed.
- **Tests:** 9 were added (the search for old names outside the allowed places now covers the documents too, and the order in which an old-name file calls the new file is tested).

</details>

## v1.10.15 (2026-12-19, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.14` (published as a pre-release on 2026-12-18) and was published as a pre-release on 2026-12-19 (tag `v1.10.15` = commit `983c5eb13d8af0ebe66de543ad5776466d744870`). The kit version shown on screen is `카카오톡 키트 1.10.15`. The declared automated tests number 1424 (6 tests for the confirmation questions and cancel texts were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Input guidance:** Each question for consent, PATH registration and PATH removal first says why a person must confirm it (consent is about your responsibility for use and how personal information flows; registering and removing change your own account's PATH) and how to type the answer (Korean input mode with the Han/Eng key; pasting also works). `설치.bat` and `되돌리기.bat` show the same input hint first, and when they end because the consent step did not finish they say to follow the guidance shown just above, and if you cancelled the consent they say what to do next (open `설치.bat` again, or run `.\kakao.cmd consent --human` yourself at the keyboard).
- **Note on `Terminate batch job (Y/N)?`:** A Windows batch file asks this question when you press Ctrl+C. `설치.bat`, `되돌리기.bat` and the consent question now say first that N only declines ending the batch, and that you should check the current step and result on the screen and follow that step's guidance. The kit does not answer this question for you.
- **Cancel texts by task:** The single PATH cancel text (`path.cancelled`) is split into one for registering (`path.add.cancelled`) and one for removing (`path.remove.cancelled`). Each says that the input was not the same as the confirmation word, that only that task was not done (for registering PATH stays as it was; for removing the registration stays as it was), and how to do it again. They do not claim that nothing at all changed overall (results of an earlier step, such as a consent already saved, can remain). The text for not consenting now reads `동의하지 않아 동의를 기록하지 않았습니다.` (consent was not recorded).
- **No safety change:** The confirmation words (`동의합니다`, `등록`, `해제`) must still match exactly, and no new English words are accepted. `--human` still works only when a person types at the keyboard, and the kit never types the consent answer for you.
- **Not changed:** the allowed keys, the guards, sending and its verdict, `--human` keyboard input, the comparison rule (exact match of the word), the protected values and the public response codes (exit codes and error code names; the internal keys of the notice texts were split by task).
- **Tests:** 6 were added (2 for consent, 4 for PATH registration and removal).

</details>

## v1.10.14 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.13` (published as a pre-release on 2026-12-18) and was published as a pre-release on 2026-12-18 (tag `v1.10.14` = commit `296e2a136c7b7a87967ea25cd013624ff2364367`). The kit version shown on screen is `카카오톡 키트 1.10.14`. The declared automated tests number 1418 (8 tests for the save retry were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Stronger save retry:** The settings and the send record are first written to a temp file and then swapped into the place of the original file. This step very rarely failed with the error `0x80070497`. It is now retried up to 4 times, at 50, 100, 200 and 400 milliseconds, the same way as the `0x80070020` that was already retried. That a virus scanner or an indexing program briefly holding the file is the cause is only an **assumption** and was not confirmed. If it still fails, the save is refused as before and the original file stays as it was.
- **Save lock:** Reading, changing and swapping the settings are now held under the same lock, so that saves cannot overlap.
- **Not changed:** the allowed keys, the closing method, all guards, sending and its verdict, contact with KakaoTalk, the notice texts and the error keys.
- **Tests:** 8 were added (they check the retry for both the settings and the send record, and that the original file stays unchanged when the retries run out).

</details>

## v1.10.13 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.12` (published as a pre-release on 2026-12-18, tag target `016a7188f50762bc3d3e5ca77f37044c84bff01f`) and was published as a pre-release on 2026-12-18 (tag `v1.10.13` = commit `b6a3d505752ccbef0f74b37c317d7fc27cb13dc1`). The kit version shown on screen is `카카오톡 키트 1.10.13`. The declared automated tests number 1392 (1 test for cleaning up the input-box reading child process was added). Sending to the real KakaoTalk has still not been checked.

### Cleanup after v1.10.13 was published

**2026-12-18 · same number (1.10.13) · documents only**

Only the guides (Korean and English) and this file were edited. The code, the tests, the kit version and the declared test count (1392) are unchanged.
- **Publication status:** `v1.10.13` had already been published as a pre-release, but the leftover "to be published" wording and the guide's "latest pre-release" notice (`v1.10.12`) were still there. They now show the real published values.
- **Top line:** The test-result history, which had grown too long, was moved to the "Test results" section of Chapter 18 of the guide (content unchanged), and the top now shows the steps for first-time users.
- **First-use steps and quick-start step 3:** The `시작.bat` window that shows the consent notice cannot take typed commands. So the guides (Korean and English) now say to close that window, open a new PowerShell in the kit folder and type the consent command there (the top 4 steps, quick-start step 3 in Chapter 5, and the `시작.bat` description in Chapter 4). The lead-in of the history in Chapter 18 was also corrected to say "run records of some versions and declared counts per version".
- **Mismatches fixed:** The old version number in the sample JSON now shows the current version, the English guide's sentence about checking that a room opens at 150% scale now matches the Korean guide, and the glossary gained `PATH` and pre-release.

**2026-12-18 · same number (1.10.13) · guide split**

The guides (Korean and English) were split into one file per chapter, and the English changelog file was added. The code and the kit version are unchanged, and the declared number of tests changed from 1392 to 1410 (tests that check the split were added).
- **Where it was split:** `README.md` and `README.en.md` keep only the table of contents, the quick start and the links to chapters, and the other chapters moved to `docs\guide\ko` and `docs\guide\en`, one file per chapter (the text is unchanged, and html is built for them too). Old chapter links lead to the new place through a pointer line left at the same spot.
- **English changelog:** `CHANGELOG.en.md` translates v1.10.13 to v1.10.0, and the older versions are linked to the Korean `CHANGELOG.md`.

### What is in this number
- **Stronger cleanup of the input-box reading child:** After a send ends, the kit cleans up the child PowerShell (started by the kit itself) that reads the input box. The code now guards once more against the case where reading `HasExited`, which asks whether the child has ended, fails. Even if the value cannot be read, the kit does not assume the child has ended: it tries `Kill` on that child, checks again, and records `stuck` only when it still cannot confirm that the child ended. Windows PowerShell 5.1 reads a failing property as no value without raising an exception, so the earlier code already tried `Kill` once, and the real behavior in the current environment does not change. This is a **hardening (defense) of existing behavior**. The text that was read is not kept, and the verdict, the exit codes and the `--json` format do not change.
- **Not changed:** the allowed keys, the closing method, all guards, sending and its verdict, contact with KakaoTalk, the notice texts and the error keys.
- **Tests:** 1 was added (a hardening test: with a fake process object whose real .NET property throws, it checks the `Kill` attempt, `stuck`, `timeout`, the normal result and 1 cleanup call. The code before the fix also passes it, so it is not proof against regression but a lock on the existing behavior).

</details>

## v1.10.12 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.11` (published as a pre-release on 2026-12-18, tag target `03702fa45a76824ccd51c1be95eb1eada51904b9`) and was published as a pre-release on 2026-12-18 (tag `v1.10.12` = commit `016a7188f50762bc3d3e5ca77f37044c84bff01f`). The kit version shown on screen is `카카오톡 키트 1.10.12`. The declared automated tests number 1391 (2 tests for the short help list were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Short help list (`kakao help --brief`):** It prints a small JSON (about 5 KB) that holds only the names, aliases and one-line descriptions of the commands and subcommands. It is an optional feature for AI tools that find the full `kakao help --json` (about 22 KB) too heavy to read at once. For detailed usage, `kakao help <명령> --json` returns only that one command. `--brief` is used once, without a topic, and always prints one line of JSON (you may add `--json` as well). The JSON that comes out holds `kitVersion`, `brief` (true) and `commands` (`path`, `name`, `aliases`, `summary` and `subcommands`).
- **Not changed:** The shape and fields of `kakao help --json` and `kakao help <명령> --json` are the same as before (only a `--brief` entry was added to the usage, options and examples of the `help` command). The allowed keys, the closing method, all guards, sending and its verdict, and contact with KakaoTalk did not change.
- **Tests:** 2 were added (how the help request is read and the shape and size of the short list; and, on the real command line, the exit code, the one-line output and the unchanged full output of the `help --brief` family; wrong use gives exit code 1).

</details>

## v1.10.11 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.10` (published as a pre-release on 2026-12-18, tag target `e4da9c7`) and was published as a pre-release on 2026-12-18 (tag `v1.10.11` = commit `03702fa45a76824ccd51c1be95eb1eada51904b9`). The kit version shown on screen is `카카오톡 키트 1.10.11`. The declared automated tests number 1389 (7 tests for observing the input-box reading were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Observing the input-box reading (log only):** Only for a send in which the room was closed once and opened again, the kit only reads the input box and writes its state just before pasting (S2, the existing reading) and once after the whole send is finished (S4) at the end of the `unknown` line of the log, in the form `input=empty/draft` (each field is `empty`, `draft`, `unknown`, `timeout`, `stuck` or `-`; a failed or unclear reading is `unknown`, a field given up on after passing the time limit is `timeout`, and a field that was not read is `-`). Nothing is read between `Ctrl+V` and `Enter`. The text that was read is not kept anywhere. The result field of the log has no room name, title or body (only fixed words and numbers) and stays within 240 characters. The existing `Room` field keeps the existing behavior of the local log file (it is not written for `--stdin` or `--json` runs). The log line of a send that did not reopen the room is unchanged.
- **Not used in the verdict:** The confirmed/unknown verdict, the exit codes, the key order and the `--json` format do not change. The reading after `Enter` happens only once, after the `Enter` check, the clipboard restore and the comparison (the verdict) are all settled and before the room is closed, and the verdict stays the same even if the reading is late, throws or hangs. The reading only looks up a property in one child PowerShell process started by the kit itself (no new keys, clicks or focus changes; it prints neither the room name nor the text that was read, and returns only one word: `empty`, `draft` or `unknown`). If it passes the time limit (1 second, much shorter than the existing key deadline of 25 seconds), the kit ends that child process (only the one the kit started) and records `timeout`. Once the child has started, whichever way it ends (normal, timeout or a stream exception), the kit checks that the child has ended, and if it cannot confirm that or the ending fails, it records `stuck` instead of `timeout`. This reading comes after the verdict is already settled, so it does not affect the key deadline or the clipboard restore, and the release of the run lock can be pushed back by up to about 1.5 seconds (not counting the process-start call itself): the limit of 1 second, which includes the child's start-up time, plus 0.5 seconds of waiting for it to end. If `Enter` was blocked by the deadline or a guard, or the send was aborted, the kit does not read after `Enter` and records `-` in the last field. A send in which the room was reopened still cannot be confirmed this time either.
- **Not changed:** the allowed keys (`Ctrl+S`, `Ctrl+V`, `Ctrl+C`, `Ctrl+F`, `Enter` and `Esc`), the closing method, all guards, the notice texts and the error keys.
- **Tests:** a net 8 were added (the verdict and the log line in every reading combination, the reading order being after the paste, after the comparison and before the room closes, `-` and skipping the reading on abort, no token when there is no recycling, no reading between `Ctrl+V` and `Enter` even when a reading function is given to the paste, a child that never ends being ended at the limit with 0 processes left, and cleanup and the `stuck` record on every path after the child starts).

</details>

## v1.10.10 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.9` (published as a pre-release on 2026-12-18, tag target `6cb3bd5`) and was published as a pre-release on 2026-12-18 (tag `v1.10.10` = main `e4da9c7`). The kit version shown on screen is `카카오톡 키트 1.10.10`. The declared automated tests number 1381 (2 tests for the unknown-result log and notice were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Unknown-result log:** On the path where a send ends with an unknown result after sending (a normal ending), there was no stop line, so no reason was left. Now the `unknown` line of the log holds the reason (`reason=notVerified`, `inputInterrupted` or `reopenedUnverifiable`), whether the room was closed once and opened again (`reopened=1`) with the time it took (`reopenMs`) and the end state (`end=ok`), and the room-list comparison state (`verify=true`, `false` or `threw`). `verify=threw` appears only when an exception propagated outside the comparison step (`VerifySent`). The default comparer catches an export exception inside and turns it into false, so an export failure is left as `verify=false`. The result field has no room name, title or body (only fixed words and numbers) and stays within 240 characters. The existing `Room` field keeps the existing behavior of the local log file (it is not written for `--stdin` or `--json` runs). `popupMs` is a value of the first check stop, so it is absent on this path; in the same sense, the time the recycling took is left as `reopenMs`. The confirmed line is unchanged.
- **Notice text:** If a send in which the room was closed once and opened again ends unknown, the notice says "Because the room was closed once and opened again, it was not automatically treated as confirmed. Please check in the room yourself … do not send again before you check." It does not claim that the message was sent. Any other unknown result keeps the existing wording.
- **Not changed:** the verdict (a recycled send cannot become confirmed), the allowed keys and the closing method, all guards, the `--json` format (the `data` fields), the exit codes and the error keys.
- **Tests:** 2 were added (the reason, the reopening, the time and the comparison state in the unknown log line and the notice, and unknown and confirmed lines without recycling staying the same).

</details>

## v1.10.9 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.8` (published as a pre-release on 2026-12-18) and was published as a pre-release on 2026-12-18 (tag `v1.10.9` = main `6cb3bd5`). The kit version shown on screen is `카카오톡 키트 1.10.9`. The declared automated tests number 1379 (32 tests for recycling the send room, 1 test for the log length and 3 tests for the failure of the window-close request and the final check were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Recycling the room once when the export-complete window blocks the front:** In a real-use log, the completion window (`EVA_Window_Dblclk`, 300x227, owned by the room window) that stays beside the room after the baseline export held the front almost like a modal window while the room window was open, so raising the window went to that window and waiting 30 seconds did not help. So only for a room the kit opened itself, if right after the baseline export the front is a small new window owned by that room (a window that did not exist before the baseline export), the kit closes the room once and opens it again. After confirming that both the room window and that completion window are gone, it reopens the room with the existing room-opening step, checks the draft in the input box again (and asks the person again whether it is empty), and then passes every existing guard (foreground and human-touch detection) again from the start. The 25-second key timer starts after that.
- **Stops:** If a window remains within 5 seconds or the room cannot be reopened, it stops with exit code 8 (`send.focusRequired`, site `send-recycle`) with 0 message keys. A room opened by a person (a room that was already open) is not closed. If the reopened room is not a room the kit opened, it stops with `send.alreadyOpen` and does not close it.
- **Recheck just before closing and a stricter verdict:** Just before closing, it checks again the process and window number of the room that was first opened (the values noted when it was opened), the ownership relation between the completion window and the room, human-touch detection and the full window list (including hidden windows; target windows are not filtered by a list of process names). If any one of them is uncertain, it never sends a close request to that room (the final cleanup does not close it either) and stops with exit code 8 (0 keys, site `send-recycle`, result `unsafe`). Recycling is done only in the order [check everything → 1 close request → check it vanished → reopen] inside one function, and the close call is in that one place only. If the request fails or the system does not accept it (`PostMessage` is false, `closeFailed`), it neither waits nor reopens. If the window list cannot be read, only hidden windows remain, or time (5 seconds) runs out, a window that vanished is not counted as closed (`stillOpen`; near the deadline it rests only for the remaining time and looks once more at the deadline), and then it neither reopens nor sends a second close. A send after recycling cannot become confirmed because the origin of the new text is unknown, and it is always reported as unknown. If the input box was "empty" before recycling but is "unknown" after reopening, it stops.
- **Completion window:** A person may also press [OK] on the completion window.
- **Log:** Only the recycling attempt and its result (`ok`, `stillOpen`, `openFailed`, `closeFailed` and `unsafe`) and the time it took (ms) are kept; there is no window title, room name or body. Also, the cause of `popupMs` and `end` going missing from the stop log lines was that the result field of the log was cut at 120 characters; it was fixed to keep up to 240.
- **Not changed:** the range of the allowed keys (`Ctrl+S`, `Ctrl+V`, `Ctrl+C`, `Ctrl+F`, `Enter` and `Esc`) and the closing method (`WM_CLOSE` to the exact title), the 2-second continuous front check, the idle check, human-touch detection and the guard just before keys. There are no new keys, clicks, `AttachThreadInput` or Alt workarounds, and no guard was loosened. `SendReadyApproved` and `config\verified-versions.json` did not change.
- **Final check right before the close request:** The close in recycling re-looks up the window name and title, and right after that, just before the close request, checks once more the first process number (including a direct comparison with the process number of the completion-window sample) and the current front/ownership/human touch. If any one does not match, it does not send the request and stops with exit code 8 (`unsafe`). The ordinary close path is unchanged.
- **Tests:** 36 were added (0 close requests if a hand touch, a front change or a process change happens during the close lookup; the window list before recycling is also the strict list; the close request not being delivered (false return); the 5-second boundary; 5 uncertain cases just before closing; a front window change; one failed close request; hidden windows, a failed list read and a timeout; no confirmed after recycling (the real comparison path, including the case of 1 added text in the same minute with the same body); keeping the comparison path; the stop from empty to unknown; source checks; one successful recycle; exit code 8 if a window remains; no recycling for a room opened by a person; the key-call set unchanged; handling a new message after the baseline export; a stop if re-checking the draft after reopening fails; no title or room name in the log; `popupMs` and `end` in the stop log; and the 240-character result field).

</details>

## v1.10.8 (2026-12-18, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.7` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-18 (tag `v1.10.8` = main `be6f75f`). The kit version shown on screen is `카카오톡 키트 1.10.8`. The declared automated tests number 1343 (3 tests for waiting for a small new window were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Maximum wait for the small new window raised from 5 seconds to 30 seconds:** In a real-use log (`v1.10.7`), the kit correctly recognized the small new window (`EVA_Window_Dblclk`, 300x227) owned by the room window, but waiting 5 seconds was not enough, and that window vanished by itself after about 40 seconds although no person closed it. Input 0, hand-touch detection and trying to raise again at every 0.25-second interval, the rule that a raise is not accepted even if it succeeds after the deadline, the process-number and window-number checks, exit code 8 and the site name (`input-focus-popup`) are unchanged. If a window other than the room window gets ahead, it stops at once.
- **Log:** When it stops, the log keeps the time already waited (`popupMs`) and the reason it ended (`end`: `raised`, `timeout`, `front-changed` or `lookup-failed`). The window title, room name and body are not recorded.
- **Good to know:** The 25-second key limit of a send is a separate timer that starts after room opening, the baseline export, the focus check and the draft recheck are finished, and it has nothing to do with this wait. This wait is used during a send's room opening, baseline export and input-box focus check, and it is not called in the `Ctrl+V` and `Enter` steps just before keys. While waiting, key input is 0, and if the room window does not get in front even after the time, it stops with exit code 8 without the `Ctrl+V` and `Enter` for the message (the keys for room opening and the baseline export may already have been used before that). If the small window vanishes within the deadline (for example at 26 seconds) and every later check passes, the send can go on as it is.
- **Not changed:** the 2-second continuous front check, the idle check, human-touch detection, the guard just before keys and the range of the allowed keys (`Ctrl+S`, `Ctrl+V`, `Ctrl+C`, `Ctrl+F`, `Enter` and `Esc`) are unchanged. There are no new keys, clicks, window closing, `AttachThreadInput` or Alt workarounds.
- **Tests:** 3 were added (proceed if it vanishes after 20 seconds; exit code 8 and timeout if it vanishes after more than 30 seconds; stop at once if another window gets ahead after 20 seconds). The 5-second value in an existing test was changed to 30 seconds.

</details>

## v1.10.7 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.6` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-17 (tag `v1.10.7`). The kit version shown on screen is `카카오톡 키트 1.10.7`. The declared automated tests number 1338 (24 tests for waiting for a small new window were added). Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Waiting with 0 input until the small new window goes away:** In non-interactive mode (`--non-interactive` or `KAKAO_NON_INTERACTIVE=1`), when raising the window has failed 3 times and the front is an "untitled small new window" of the same KakaoTalk process (not the room window or the main window, with the same process number as the target room window, and 600 or less in both width and height), the kit no longer stops at once with exit code 8. It waits up to about 5 seconds (at 0.25-second intervals). While waiting it does no keys, clicks or window closing; at each interval it first checks whether a person touched the input (if so, it stops right there) and tries to raise the room window again. On each turn it reads and classifies the front window only once, and unless it is that small window it was waiting on, the room window or no front window, it does not raise and stops at once (`front-changed`). If it cannot read the process number, title or size, it does not count it as a small window, so it does not wait (and if it was already waiting, it stops at once with `lookup-failed`). The deadline (5 seconds) is checked both before and after each raise starts, and after the deadline even a successful raise is not counted as success and it ends with exit code 8 (`timeout`). Only when the room window became the front within the deadline does it go on through the existing front check (2 seconds in a row). If the window never goes away, or the front is another process, a window with a title or a large window, it stops with exit code 8 as before, and the site when it waited for a small window is `input-focus-popup`. Interactive mode is unchanged.
- **What is kept when it stops:** If it stops while waiting for a small window, the log (`reason=`) gains that window's kind (class), size, ownership relation (room window/main/none/other), whether the room window was active, the time waited (ms), whether the raise succeeded (`raised`, which does not mean the window was closed) and the reason it ended (`end`: `timeout`, `front-changed` or `lookup-failed`). It holds no window title, room name or body. With this, next time we can narrow down which window blocked the front and why (the cause has not been confirmed yet).
- **Not changed:** the 2-second continuous front check, the idle check, human-touch detection, the guard just before keys and the range of the allowed keys (`Ctrl+S`, `Ctrl+V`, `Ctrl+C`, `Ctrl+F`, `Enter` and `Esc`) are unchanged. There is no new key, click, window-closing, `AttachThreadInput` or Alt-workaround code, and the new Windows call (reading whether a window is active) exists in one place only, `src/lib/Win32.ps1`. `SendReadyApproved`, `config\verified-versions.json` and `LICENSE` did not change either.
- **Tests:** 24 were added (no raise if a long foreground lookup passes the deadline, no waiting if the main window number is unknown, a last-error check for a title length of 0, one lookup of the process number and sample consistency, checking that the room window number matches the process number, losing the foreground again, a success after the deadline not counted, other process numbers and the main and room window numbers excluded, a read failure rejected, the time limit, and checks of 0 click, close and key calls, including: proceed if it vanishes midway; if it never vanishes, exit code 8 and 0 keys after about 5 seconds; stop at once if a person touches the input while waiting; no waiting for another process, a titled window or a large window; interactive mode does not enter the waiting path; the limit and interval constants are fixed; no title or room name in the log; and a source check that there are no new keys, `AttachThreadInput` or Alt workarounds).
- **Known limits:** We have not yet confirmed why that small window takes the front (activation of its owner window, reactivating itself, or Windows' foreground lock). This change only reduces the cases where the window soon goes away, and it was not confirmed on the real KakaoTalk.

</details>

## v1.10.6 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.5` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-17 (tag `v1.10.6` = main `786022e`). The kit version shown on screen is `카카오톡 키트 1.10.6`. The declared automated tests number 1314 (6 tests for rechecking window raising in non-interactive mode were added). Sending to the real KakaoTalk has still not been checked.

### Cleanup after v1.10.6 was published

**2026-12-17 · same number (1.10.6) · documents cleaned up after publication**

To match the pre-release publication of `v1.10.6` (main `786022e`), the "to be published" wording in `CHANGELOG.md` and the 4 editions of the Korean and English guides was changed to "published". The isolated full test run of the earlier PR commit `ed4f1f9` was run once and gave 1754 passed · 4 failed · 0 skipped (the hidden console used for the run was CP949, so 4 Korean-output assertions in `Cli.Tests` failed). Running only `Cli.Tests` again in a normal UTF-8 console gives 29/0/0, which resolves those 4, and the 1758 passes from the two records together are the range that was confirmed (it is not the result of running everything in a UTF-8 console in one go). The 8 affected test files at the final PR commit `2d6c379` give 834/0/0 (Foreground 25 · Send 161 · Guard 61 · Sim 459 · Readme 39 · Bootstrap 47 · AiCompat 13 · Cli 29). The commit whose file tree equals main `786022e` after the merge is `2d6c379`. Only documents were edited; the code, the settings and the version (1.10.6) are unchanged, and no new pre-release is published.

### What is in this number
- **Resting and then retrying the window raise in non-interactive mode:** When `open`, `export` or `send` is called with `--non-interactive` (or `KAKAO_NON_INTERACTIVE=1`), the kit tried raising the KakaoTalk window without keys or clicks, and if the front was not the target it stopped at once with exit code 8 (`focus.required`). Now it rests 0.45 seconds and tries to raise it up to 2 more times. Each time it raises, it first checks whether a person touched the keyboard or mouse (if so, it stops right there), and it accepts the window as the front only when the result is exactly one real `true`. If the front condition is still not met in the front-wait check that follows the retries (2 seconds in a row), it stops with exit code 8 as before. Even if the third raise fails, if the target window is then the front and stays so for 2 seconds, the existing path goes on. The interactive flow (where a person clicks) raises once and keeps the existing wait.
- **What is kept when it stops:** The error and the log (`reason=`) keep only the site (`room-main`, `room-window` or `input-focus`), the number of tries and the name of the process that was in front at that time (for example `reason=focus.required site=room-main tries=3 front=...`). They hold no window title, room name or body. If the process name is not within 40 characters of English letters, digits and `_.-`, it is written as `unknown`. When `send` stops after it has saved an attempt number, the same information is kept in the `send.focusRequired` record.
- **Not changed:** the 2-second continuous front check, the idle check, human-touch detection and the guard just before keys are unchanged. There is no new key, click, `AttachThreadInput` or Alt-workaround code (a test checks that the new part makes no key or click calls). The front verdict still compares by top-level window number as before and was not changed. `SendReadyApproved`, `config\verified-versions.json` and `LICENSE` did not change either.
- **Tests:** 6 were added (the recheck order and rest time, accepting only exactly one real `true`, the error information and log wording at the three sites, an immediate stop if a person touched the input, continuing when the raise still failed after three tries but the front check that follows passes, interactive mode raising only once, and no keys or clicks in the new code). The expected log wording of the non-interactive scene test gained the site and the number of tries.
- **Known limits:** This change only reduces the cases where the window becomes the front late. If another window is really in front, or Windows' foreground lock blocks it, it stops as before (this was not confirmed on the real KakaoTalk).

</details>

## v1.10.5 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.4` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-17 (tag `v1.10.5` = main `337267a`). The kit version shown on screen is `카카오톡 키트 1.10.5`. The declared automated tests number 1308 (this change edited existing tests and added no new ones), and only the excluded keys of the send safety guard changed. Sending to the real KakaoTalk has still not been checked.

### Cleanup after v1.10.5 was published

**2026-12-17 · same number (1.10.5) · documents cleaned up after publication**

To match the pre-release publication of `v1.10.5` (main `337267a`), the "to be published" wording in `CHANGELOG.md` and the 4 editions of the Korean and English guides was changed to "published" and to the real test results. The isolated full test run of the PR commit `00c8ff0` is 1753 passed · 0 failed · 0 skipped (after that, 10 document files and `src/lib/Win32.ps1` differed up to `1d77461`), and the 6 affected test files give 350/0/0 at `1d77461`. The only commit whose file tree equals main `337267a` after the merge is `1d77461`. Only the documents and one duplicate assertion line in 1 test were edited; the code, the settings and the version (1.10.5) are unchanged, and no new pre-release is published.

### What is in this number
- **The Hanja key is also excluded from the pressed-key check:** Even with hands off, this PC read only two keys as pressed, the Han/Eng key (0x15) and the Hanja key (0x19) (after the hands were off, it was read 5 times and all 5 were the same. The Han/Eng key was also confirmed 20 times out of 20 earlier), and because of that `send` was blocked with `guard.keysHeld`. The exclusion list of the pressed-key check grew from the single key 0x15 to the two keys 0x15 and 0x19. For the Han/Eng key, on 2026-10-30 it was confirmed on this PC that real KakaoTalk input (1 click and 1 paste) went out without a stop. We could not separately confirm on this PC that pasting and clicking are unaffected while the Hanja key is held down, and this is a judgment based on the fact that the two keys are mode-switch keys.
- **Other keys are still blocked:** The remaining keys in the checked range (virtual key codes 0x08~0xDF), that is Ctrl, Shift, Alt, Esc, Delete, the Windows key and letter keys (for example `A`), still stop the input if even one is held down. The tests check that the exclusion list is exactly the two keys 0x15 and 0x19, that it passes when those two keys are pressed, and that it rejects because of another key when one is pressed together with the two keys.
- **Guides:** The places that said only the Han/Eng key is an exception (the guard description, the action in Chapter 15 and the table) were changed to the Han/Eng key and the Hanja key.
- **Not changed:** The other safety guards, `SendReadyApproved`, `config\verified-versions.json` and `LICENSE` did not change. We could not confirm whether these two keys are the only problem on other keyboards and input methods.

</details>

## v1.10.4 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

### Cleanup after v1.10.4 was published

**2026-12-17 · same number (1.10.4) · documents cleaned up after publication**

To match the pre-release publication of `v1.10.4` (main `9397874`), the "to be published" and "candidate" wording in `CHANGELOG.md` and the 4 editions of the Korean and English guides was changed to "published" and to the real test results. Only documents were edited; the code, the settings and the version (1.10.4) are unchanged, and no new pre-release is published.


This follows `v1.10.3` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-17 (tag `v1.10.4` = main `9397874`). The kit version shown on screen is `카카오톡 키트 1.10.4`. The declared automated tests number 1308, and the isolated full test run (Test-All) was 1753 passed · 0 failed · 0 skipped (2026-12-17, run at the PR commit `54c0412`). After that, the affected tests were confirmed as 6 files 293/0/0 at `9599312` and 5 files 263/0/0 at the final `e84c7d3`. Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Unified `--json` error envelope for an unknown command:** When `--json` is added to an unknown top-level command, it now returns one line of JSON with exit code 1, `code` set to `usage.unknownCommand`, `retry` set to `never` and `next` included, instead of plain text (without `--json`, the existing plain-text guidance and exit code 1 stay as they were). The design document and the guidance wording were matched to this.
- **Better guidance for human-only and not-allowed rooms:** When `rooms add` is called after consent without `--human`, the plain-text `다음:` line shows one line in the `--human` form, and when `send` goes to a room that is not on the allowed list, both plain text and `--json` give the sequence `방 추가와 권한 변경은 사람만 직접 입력합니다: kakao rooms add <방> --type <open|self|normal> --human, 그 뒤 kakao rooms set <방> <권한> <on|off> --human` (the required `rooms add` option `--type` was included, and a test checks that typing it as instructed with only `--human` removed gives the human-only refusal (exit 7), not a usage error (exit 1)) (the safety guards and the refusal conditions were not changed).
- **A lighter `AGENTS.md` (8 KB or less):** The safety rules, the command list, the exit-code table and the `--human` ban sentence of `AGENTS.md` were kept as they are, and only the long test-run examples and the commit procedure details were moved to `docs\ai\dev-guide.md` and linked. The safety sentences that were dropped during the shortening (not overwriting or bypassing `SendReadyApproved` while it runs, a real check needing separate approval and being limited to 1 time, not opening conversation copies, and so on) were restored with their original meaning and placed in both `AGENTS.md` and `dev-guide.md` (10,222 bytes → 7,572 bytes). Splitting the structure of the `help --json` response (about 22 KB) needs a contract change, so it is not included in this number and is left only as a proposal for later review.
- **10 coverage and regression tests added:** 3 regression tests for the unknown-command `--json` and 2 guidance-wording places, 3 tests for the defense against a damaged `Send` JSON state (`Read-SendState` and `Read-SendUnresolved`), the `stdin` timeout, a file over 8 KB and the `send resolve` argument check, 2 tests for the `Consent` gate menu mode and exception re-delivery, and 2 tests for the `Uninstall` safe-folder refusal and the unverified real path of `UninstallRun` (`uninstall.unverified`) were added (declared tests from 1298 to 1308).
- **Not changed:** The send safety guards, `SendReadyApproved`, `config\verified-versions.json` and `LICENSE` did not change.

### Cleanup after v1.10.3 was published

**2026-12-17 · same number (1.10.3) · documents cleaned up after publication**

To match the pre-release publication of `v1.10.3` (main `79f3057`), the "to be published" and "candidate" wording in `CHANGELOG.md` and the 4 editions of the Korean and English guides was changed to "published" and to the real test results. Only documents were edited; the code, the settings and the version (1.10.3) are unchanged, and no new pre-release is published.

</details>

## v1.10.3 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.2` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-17 (tag `v1.10.3` = main `79f3057`). The kit version shown on screen is `카카오톡 키트 1.10.3`. The declared automated tests number 1298, and the isolated full test run (Test-All) was 1735 passed · 0 failed · 8 skipped (2026-12-17, run at the PR commit `fa53405`; the 8 skipped are `Clip.Tests.ps1`, skipped automatically to protect the clipboard image). After that, the commit that edited only 1 test file and documents (`be5807d`) was confirmed with the affected tests (`Cli.Tests.ps1` 26/0/0, `Readme.Tests.ps1` 39/0/0, total 65/0/0) and the document and whitespace checks. Sending to the real KakaoTalk has still not been checked.

### What is in this number
- **Better exception loading in a non-writable environment:** `src\lib\Errors.ps1` now defines the `KakaoKitException` hierarchy 1 time in memory with a PowerShell native `class`, instead of `Add-Type -TypeDefinition`, which writes a temporary file to `%TEMP%`. Even in a read-only sandbox in `FullLanguage` mode where only writing to folders is blocked, `read --json` and the like no longer stop with `internal.unexpected` (exit 3) and return the original verdict exactly (`consent.required` and exit 5 before consent, and so on) (`ConstrainedLanguage` mode is not supported, because `ScriptBlock.Create` itself is blocked there).
- **Regression tests added:** 2 tests were added that check `read --json` (exit 5, `consent.required`), plain `read` (exit 5) and `rooms list --json` (exit 0) in a temporary `%TEMP%` and `KAKAO_KIT_HOME` where writing is blocked, plus that `Errors.ps1` does not use `Add-Type` and loads consistently when repeated (declared tests from 1296 to 1298).
- **Not changed:** The send safety guards, the consent verdict rules, `config\verified-versions.json` and `LICENSE` did not change.

### Cleanup after v1.10.2 was published

**2026-12-17 · same number (1.10.2) · documents cleaned up after publication**

To match the pre-release publication of `v1.10.2` (main `c9947b6`), the "to be published" and "candidate" wording in `CHANGELOG.md` and the 4 editions of the Korean and English guides was changed to "published" and to the real test results. Only documents were edited; the code, the settings and the version (1.10.2) are unchanged, and no new pre-release is published.

</details>

## v1.10.2 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

This follows `v1.10.1` (published as a pre-release on 2026-12-17) and was published as a pre-release on 2026-12-17 (tag `v1.10.2` = main `c9947b6`). The kit version shown on screen is `카카오톡 키트 1.10.2`. The declared automated tests number 1296, and the isolated full test run (Test-All) was 1733 passed · 0 failed · 8 skipped (2026-12-17, run at the PR commit `f49b9ec`; the 8 skipped are `Clip.Tests.ps1`, skipped automatically to protect the clipboard image). After that, the 3-line document edit (`ebf323c`) was confirmed with the guide test (`Readme.Tests.ps1` 39/0/0) and the document and whitespace checks.

### What is in this number
- When a send stops after saving an attempt number, or its result is unknown, the cause wording and the warnings are now chosen by a **per-key allowed list** instead of a string regex filter. Original text that recommends retrying, running again or deleting the record file (`clip.notSta`, `room.notAllowed`, `error.configCorrupt` and so on) is replaced by a dedicated safe wording, and the cause of a stalled save window is unified as `export.stopped` for both the human screen and `--json`. A warning that is not on the allowed list is not dropped but shown as a fixed warning 1 time, and when there is no warning, `warnings` in the JSON always stays an empty array (`[]`).
- A rule was added to `AGENTS.md` and the three tool guides (`claude.md`, `codex.md` and `agy.md`): pass `code` on exactly as written, including the dots and letter case, and pass `needsHuman` on as a string or `null`, without turning it into a boolean (`true`/`false`).
- Because the migration of existing data is on hold, `home.advice.keep` and the wording of plans in the guides and the design document were corrected to match the current on-hold state.
- 8 tests for the send allowed list and warnings and 1 test for the AI guides were added (declared tests from 1287 to 1296).

### Not yet available
The feature that automatically moves existing data from a Korean-named user folder is currently on hold. A check of sending on the real KakaoTalk and a check of the focus returning after `Ctrl+S` do not exist yet.

</details>

## v1.10.1 (2026-12-17, pre-release published)

<details>
<summary>Show details</summary>

This is the pre-release after `v1.10.0` (published as a pre-release on 2026-12-16), published on 2026-12-17 (main `6c36148`). The kit version shown on screen is `카카오톡 키트 1.10.1`. The declared automated tests number 1287, and real sending was not tested. One thing changed: **`26.11.0.5380` was added to the list of tested KakaoTalk versions.**

### What is in this number

- **`26.11.0.5380` added to the verified list:** On 2026-12-17 the user approved with "add 26.11", and `26.11.0.5380` was added to `config\verified-versions.json` (the existing `26.9.0.5337` and `26.10.0.5364` were kept as they are). A version outside the list (for example `26.9.1.5339`, `26.10.1.0` or `26.11.1.0`) still stops with exit code 4 as before.
- **Real-use check status (stated as it is, confirmed on 2026-12-17):** Comparing 14 items of the window structure gave **13 matched / 0 mismatched / 1 not confirmed**. The 13 that matched are items 1 to 7 (the process `KakaoTalk`, the installed and running version lookup `26.11.0.5380`, the main window title `카카오톡`, the `EVA_` container, `OnlineMainView_`, `ChatRoomListView_` and `ChatRoomListCtrl_`), items 9 to 12 (the test room's window title, 1 input box `RICHEDIT50W`, the UIA patterns and the empty-state text `메시지 입력`), and items 13 to 14 (in the test room, the save dialog `다른 이름으로 저장`, `#32770`, owner = the room window, and finding 1 file-name box with a kit function and confirming its focus). The 1 that could not be confirmed is item 8 (the main window search list `SearchListCtrl_`, excluded by design). Saving and real sending were not done.
- **Not changed:** The send safety guards, `SendReadyApproved`, `LICENSE` and the product behavior code did not change.

### Cleanup after v1.10.0 was published

**2026-12-17 · same number (1.10.0) · test wrap-up cleanup**

The clipboard test comments were corrected to match the real behavior (only the text is read back to check, and an empty state is cleared), and the code was hardened so that a body error is not hidden even when both the body and the restore fail. The global registration (PATH) partial-recovery test now directly checks that the empty `Env` key before re-registration has no other values or subkeys. Only test files were edited; the product code, the version and the test count (1287) are unchanged, and no new pre-release is published.

**2026-12-17 · same number (1.10.0) · test hardening**

The outer restore of the clipboard test was hardened to read the text again and check it after putting it back, and a comment saying that only text is restored (formats such as HTML and RTF do not come back) was written in the test file. For the global registration (PATH) partial-recovery test, 1 test was added that checks that the empty `Env` key before re-registration stays as it is when PATH is written, then fails, and then rolling back the record also fails (declared tests 1287). Only the tests and the document counts were hardened; the product code and the version are unchanged, and no new pre-release is published.

**2026-12-17 · same number (1.10.0) · command structure and room-setting guidance cleanup**

The start of the design document now sums up the current commands and how to read their results, and the earlier design was kept as a preserved record. The Korean and English guides now say that the setting about unfinished text (`noDraft`) cannot be checked from the room list alone. Only documents were edited, and no new pre-release is published.

**2026-12-17 · same number (1.10.0) · guidance for first-time users and AI tools**

Examples of checking the version in a command window and fixes for each on-screen message were added to the Korean and English guides. The safety rules to copy into an AI tool, the permissions for each room and the cases a person must check directly were also gathered. 3 document tests were added, including checking the examples in both guides against the real help.

**2026-12-17 · same number (1.10.0) · documents and tests added**

Guides for using the kit with Claude, Codex and agy, and a shared skill, were added. In [Check before sending](AGENTS.md#보내기-전-확인) you can see what a person must check directly and the cases where you must not send again. 12 tests that check Korean output, exit codes and whether the guides match the real commands were added. The kit's behavior is unchanged and no new pre-release is published.

</details>

## v1.10.0 (2026-12-16, pre-release published)

<details>
<summary>Show details</summary>

`v1.10.0` is the latest pre-release, published on the same day after the merge (tag `v1.10.0` = main `95d61d1`). The declared automated tests number 1271. In the isolated full test run (Test-All), including the simulation scenes, 1716 passed and failures and skips were 0 each. The file tree of the commit `5374c4a` of PR #100, tested on 2026-12-16, is identical to main `95d61d1` after the merge.

### What is in this number

- If you press `4` in the number menu and type the name of an allowed room, it saves the conversation with `export --room "<방>" --human`. On a KakaoTalk version that has not been tested, it asks whether to continue. Opening a room may leave a read mark.
- `1` shows the preview and then the real send command, in that order. Check first with `--dry-run` and try only in the test room. Add `--yes` only when a person types it directly.

### Not yet available

There is no feature to send a message directly from the menu. We have not tested saving from this menu on the real KakaoTalk, or sending with the commands it shows.

</details>

## Older versions

<details>
<summary>Show details</summary>

Versions `v1.9.0` and older are not translated into English. They are all in the Korean [CHANGELOG.md](CHANGELOG.md), starting from [v1.9.0](CHANGELOG.md#v190-2026-12-16-시험판-게시됨).

</details>
