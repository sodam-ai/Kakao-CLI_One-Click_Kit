<a id="about"></a>
## 1. What is this project?

This toolkit works with KakaoTalk for Windows through `kakao.cmd`. Open `2_메뉴열기.bat` to check the kit version and, if you have already given consent, open the numbered menu.

### Why is it needed?

KakaoTalk has no official command feature (API) that programs can use. So this kit works **only by pressing, on your behalf,** the keys a person would press on the keyboard (paste `Ctrl+V`, send `Enter`, save a chat `Ctrl+S`). It is being built with two kinds of users in mind.

1. After giving consent, use the numbered menu to save chats, read or search saved chats and manage allowed rooms.
2. AI assistants can request JSON by appending `--json` to the commands listed under "JSON output" in Chapter 8.

### What it aims to do (goals)

- Send messages only to rooms that I have allowed
- Read chats: uses KakaoTalk's official "Export chat" feature
- Search keywords in chats that were saved earlier
- Check the environment, install, update and uninstall
- When something goes wrong, leave an explanation in Korean that non-developers can understand, plus a record (log)
- Uninstalling never touches the KakaoTalk app or your chat data

### What it does not do (non-goals)

- Decrypting KakaoTalk's chat storage (DB) or analysing or modifying the app: this may conflict with the terms of service, so it is decided that this kit will not use that approach.
- Real-time monitoring, auto-reply bots, sending to many rooms at once
- Reading or sending non-text messages such as photos and files
- Messengers other than KakaoTalk, macOS (Mac), smartphones

### What was used as a reference

There is an open-source tool for macOS only (named kakaocli), but it works only on a Mac and could not be used on Windows. So the same goal was **built from scratch for Windows, and no code from that tool was used.**

### The 4 promises set by the user

| Promise | Status now |
|---|---|
| The administrator permission (UAC) window never appears | ✅ The kit does not request administrator rights, register services or scheduled tasks, or write to Program Files. When a person adds or removes the kit from PATH, it updates only the current user’s PATH entry and the registration record under `HKCU\Software\KakaoKit` (Chapter 7, "Global registration"). |
| English menus are written in Korean or in Korean plus English | ✅ The menu lists Korean names first and command names in parentheses. |
| Keep menu navigation short | ✅ Press a number once. Press Enter after typing text such as a room name. |
| Keep the menu simple and informative | ✅ Choose `4` to save a chat or `1` to see the sending commands. |

[Back to contents](../../../README.en.md)
