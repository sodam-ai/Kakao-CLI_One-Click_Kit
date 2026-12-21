<a id="prereq"></a>
## 3. Prerequisites and required programs

### Prerequisites (checklist)

- A Windows 11 computer
- One kit folder: already extracted if it came as a compressed file (.zip)
- To use `kakao open`, KakaoTalk PC must be installed and logged in. `version`, `help`, `status`, `consent`, `rooms`, `login` and `update` run even without KakaoTalk.
- (When testing) a room where only I am present, for example "Chat with myself". Testing is only ever done in a room where you are alone.
- (Optional) A web browser: needed to view the per-chapter `.html` guides under `docs\guide`. `README.md` and the chapter `.md` files can also be read in Notepad.

### Required programs (nothing extra to install)

| Program | Needed? | Description |
|---|---|---|
| Windows 11 | Needed | Verified on this PC (10.0.26300). Other versions such as Windows 10 were not checked. |
| Windows PowerShell 5.1 | Needed, no installation | Built into Windows. To check: open PowerShell from the Start menu and type `$PSVersionTable.PSVersion`; you will see 5.1.x. |
| PowerShell 7 (`pwsh`) | Not needed | Not used even if present. The kit uses only the built-in `powershell.exe`. |
| KakaoTalk PC | Needed to open a room (`open`), export a conversation (`export`) or send a message (`send`) | `status` tells you if KakaoTalk is missing. Sending was opened on 2026-12-15, but a version that is not on the list of tried versions (26.9.0.5337, 26.10.0.5364, 26.11.0.5380) is judged read-only and nothing is sent. Where to get it: on [Kakao's official KakaoTalk PC download page (www.kakaocorp.com)](https://www.kakaocorp.com/page/service/all), click `Windows` (checked on 2026-12-10). Do not use installers posted on other sites. |
| Windows Korean on-screen text reading (OCR) | Not needed | It used to be used when opening a room, to check that the search result is exactly one room name. Since 2026-11-15 opening a room does not use on-screen text reading (it was tied to the display scaling and the window size). The part (`Ocr.ps1`) and its tests remain, but no command of the kit calls it. |
| Access to the GitHub repository (web browser or `gh`) | Only when downloading | Tools for downloading from the public repository (Chapter 4). Not needed if you received the folder by USB or as a compressed file. Where to get `gh`: [the official GitHub CLI site (cli.github.com)](https://cli.github.com/). |
| Git | Developers and the repository owner only (optional) | Needed only for `git pull` and commits. Where to get it: [the Windows page of the official Git site (git-scm.com)](https://git-scm.com/install/windows). Ordinary users do not need it. |
| Administrator rights | Not needed | The UAC (administrator permission) window does not appear. |
| Internet | Not needed | The kit's code has no part that connects to the internet (checked by code search). The KakaoTalk app itself does use the internet. The internet is needed only when you click an outside link (an official site) in this guide. |
| Pester 3.4.0 | Developers only | The automated test tool. The copy built into Windows is used; it is not included in or redistributed with the kit. |
| Disk space | About 2 MB | All files managed by the repository are text files, and together they were about 1.8 MB on 2026-11-29 (including the html guides; not counting Git history or folders of other development tools). Settings and records created by use add to this separately. |
| Hardware (CPU, memory) | No set minimum | No specification was set for the kit itself, and none was measured. Any computer that runs Windows 11 and KakaoTalk PC well is enough. A keyboard (to type `y` when a person confirms) and a mouse (to click the KakaoTalk window) are needed. For display scaling, see the verified environment in Chapter 2. |
| Cost | Free | The kit has no price, subscription or paid feature, and uses no paid API or cloud. Getting KakaoTalk PC costs nothing either. Being free to download is not the same as being free to use in any way. For what you may do with it, see Chapter 17. |
