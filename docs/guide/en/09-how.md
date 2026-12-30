<a id="how"></a>
## 9. How it works (principles)

### The big picture (an analogy)

KakaoTalk is a house without an official front door (API). So this kit places a **robot hand that presses keyboard shortcuts** in place of the user. The robot hand moves only when a strict **gatekeeper (guard)** allows it, and if the gatekeeper is even slightly doubtful, it presses nothing and stops.

### Three approaches and the choice

| Approach | Description | Used? |
|---|---|---|
| A. Screen automation | Sends keyboard and mouse input on your behalf. | ✅ Used for sending and opening rooms |
| B. Official chat export | Saves the chat as a text file with KakaoTalk's own feature (`Ctrl+S`), then reads that file. | ✅ The main way of reading |
| C. Decrypting storage / analysing the app | Unpacks and reads KakaoTalk's internal data. | ❌ Not used (conflicts with the terms) |

<a id="how-sending-a-message-works-opened-by-the-users-approval-on-2026-12-15-not-checked-on-the-real-app-yet"></a>

### How sending a message works (opened by the user's approval on 2026-12-15, 7 real sends confirmed to arrive by a person)

1. Check the allowed list: only a room whose name matches character for character passes.
2. Open the room: not by clicking on the list by eye, but only through search. It stops if the main window is not on the chat list screen, if the search is not confirmed to be open, or if the title of the opened window differs from the room name.
3. Gatekeeper check: whether the window belongs to KakaoTalk, whether the window title is exactly the room name, whether it is in front, whether a person touched the keyboard or mouse, and whether any key is held down (the Hangul/English key and the Hanja key are not counted).
4. Save the clipboard: safely keeps the text you currently have copied (only when it is text).
5. Put the text to send on the clipboard and confirm it really went in.
6. Paste with `Ctrl+V` and send with `Enter`.
7. Put the clipboard back as it was and confirm it was restored. Only the letters are put back, so extra formats besides text may not be restored, and you are told when there were such formats.
8. Leave only time, command, room name and result in the record (log). The message text is not kept.

Why paste instead of typing: Korean text, emoji and long text then do not lose or change characters.

<a id="how-reading-chats-works-keep-with-export-read-with-read-and-search-export-succeeded-three-times-on-real-kakaotalk-repeat-stability-not-checked"></a>

### How reading chats works (keep with `export`, read with `read` and `search`; `export` has succeeded on real KakaoTalk, repeat stability not checked)

1. Open the room and press `Ctrl+S`. KakaoTalk's "Save as" window appears.
2. Always paste a new file name and press `Enter` to save (this prevents the overwrite question that appears when the same name exists).
3. Read the saved file. The file looks like this: line 1 `<room name> 님과 카카오톡 대화`, line 2 `저장한 날짜 : YYYY-MM-DD HH:MM:SS`, the date divider `--------------- 2026년 10월 21일 수요일 ---------------`, and messages `[nickname] [오전 2:59] text`.
4. Keeping: for each room only one latest copy (`latest.txt`) and the 3 newest snapshots remain, and snapshots older than 30 days are deleted (✅ part, tested with fake files). If the room name on the first line of the file differs from the registered room, nothing is stored and it stops. Among the automatic copies, reading and searching look only at the latest one (the result shows when it was saved, with a warning when that is more than 24 hours ago; the save time is read only from the file header), and AI can read only rooms where AI reading is on. The export part does steps 1-3, and `kakao export` puts the temporary file, once its room name is confirmed, into the store before it is deleted (the sent-message check uses the same part, and it runs every time something is sent). If there is an `imported.txt` brought in by a person with `import`, it is read instead only when the save time written in it is later than that of the latest copy.

### How opening a room works (connected to `kakao open`)

1. It first checks that the room is on the allowed list. If it is not, it stops without even reading the window list.
2. If exactly one room window with the same title is already open, it uses that window (it does not close it, because the kit did not open it); if there are two or more, it cannot tell which is which and stops.
3. It checks that there is exactly one KakaoTalk main window and, by the screen names inside the window (structure), that the screen is now the chat list (or a search screen left by an earlier job). This is a read only and does not depend on display scaling or window size. If not, it stops without typing anything. On a screen it could not confirm, such as the friends tab, it does not open.
4. It waits until your hands are off the keyboard and mouse. If an earlier job left a search screen open, it first closes it with a single `Esc` (it stops if that does not close it). Then it searches in this order: open the search (`Ctrl+F`) -> paste the room name (`Ctrl+V`). It never clicks a list by eye.
5. It checks that the search being open can be read from the structure. If it cannot, it does not press `Enter`.
6. It presses Enter once to open the first result (no mouse click; confirmed in real KakaoTalk on 2026-11-15) and waits up to 8 seconds (about 15 seconds for `export` since 1.13.1) for a new window. It counts as success only when the new window's title is word for word the room name.
7. If any new window with a different title appears, it closes nothing and stops (untitled windows are left out of this count; a window with a different title cannot be confirmed as opened by the kit and may be another chat that a person opened, so close it yourself). It compares the window list again before any key and right before Enter; if a new window with a title appeared in between, or a person touched the computer after Enter, or more than one new window with the same title appeared, it also closes nothing and stops. It closes only a window that it confirmed the kit opened (its title equals the room name), and sends a single close request only to a window that belongs to KakaoTalk and whose title matches exactly. Whether it succeeds or stops, at the end it closes the search in the main window with a single `Esc` so that the next use is not blocked (it sends it only when the search reads as open, and if it cannot close it, it only leaves a warning).

Why a room window does not open has not been confirmed. On the real screen on 2026-12-23, a KakaoTalk with a separate open-chat tab did not show the open chat room when searching on the chat tab (the likely cause, but which tab was selected when the room window did not open was not recorded). The two tabs have the same screen names, so the kit can neither tell them apart nor switch between them; a person has to have the tab that matches the room selected. The kit says what to do next and, to help find the cause, adds only fixed words and a window count, taken from values it already had, to the log (the search box is not read, and these clue words hold no room name or chat; the room name column that person-mode log lines already had is unchanged).

Opening a room can show a "read" mark to the other person and cannot be undone, so not opening unless it is sure is this part's basic rule. Since 2026-11-15 it uses neither on-screen text reading (OCR) nor fixed pixel positions. Before that, the position of the text depended on the display scaling and the window size (the same window is 588x753 at 150% and 392x502 at 100%), so it stopped without opening whenever they differed from the reference. Now it reads the screen names inside the KakaoTalk window (the chat and open-chat tabs are `ChatRoomListView`, the list name changes to `SearchListCtrl` when a search is open, the friends tab is `ContactListView`), so scaling and window size do not matter. In return, the check "the search result is exactly 1 row" is gone. If another room with a similar name is the first result, that room can be opened and show a "read" mark; in that case it stops because the title differs and sends no message, and it does not close that window because it cannot confirm that the kit opened it (close it yourself). Opening alone was checked once, on the chat tab at 100% scaling on this PC, and on 2026-12-23 one save (which includes opening the room) succeeded on the open-chat tab; other scalings, the friends tab and ordinary rooms were not checked.

### What the gatekeeper blocks

- No key other than the 6 allowed keys (`Ctrl+S`, `Ctrl+V`, `Ctrl+C`, `Ctrl+F`, `Enter`, `Esc`) is ever sent.
- `Esc` is sent only to the main window (title exactly `카카오톡`), and only when the search reads as open (user approval, 2026-11-15). In KakaoTalk `Esc` closes a chat window (a mistake that really happened), so the title is checked on both sides of the code (PowerShell and C#) to keep it from ever reaching a room window, and a test enforces this.
- The ≡ menu at the top right of the window is never clicked. Inside it, "Delete all chat content" and "Leave chat room" sit right next to each other.
- Before sending, if another app's "open" or choose window (for example the Windows "open with" picker) is in front, a person closes it first. The kit does not close it. When non-interactive (`--non-interactive`) `open` or `export` stops with `focus.required` (exit code 8) and the front process is `OpenWith`, one more line of guidance is added to the on-screen text (not in `--json`). In interactive mode the kit waits for a person to click and, after the time runs out, stops with exit code 2 without this line. `send` saves the attempt number before the foreground check, so when it stops, the existing `send.focusRequired` text (check the room yourself) is shown without this line.
- "Check" and "input" are bundled into one action, so there is no gap between checking and typing in which the window could change.
- If any key is held down right before input, nothing is sent: a Ctrl combination sent while a person holds a key would turn into a wrong shortcut. **Only the Hangul/English key and the Hanja key are exempt.** On some keyboards and input methods those keys are read as held down even with hands off (confirmed on this PC), and blocking them would mean nothing could ever be sent. No other key in the checked range (0x08..0xDF) has an exception.

[Back to contents](../../../README.en.md)
