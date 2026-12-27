<a id="download"></a>
## 4. Download and installation

### How to download

**The source is in a public GitHub repository named `Kakao-CLI_One-Click_Kit`.** Get it in one of two ways.

- Way A: on the GitHub repository page click the green `Code` button and then `Download ZIP` to get a compressed file (English interface).
- Way B: if the GitHub CLI (`gh`) is installed, run `gh repo clone <owner>/Kakao-CLI_One-Click_Kit`. `<owner>` is the name of the GitHub account that created the repository.

If you received the folder directly by USB or as a compressed file, install it with the steps right below.

### How to install (copy the folder)

1. If it is a compressed file (.zip), **extract it completely first.** Right-click the file and choose "Extract All". If you run it from inside the compressed file, only some files are unpacked temporarily and it fails.
2. Put the extracted folder wherever you like. Example: `D:\KakaoKit`. A short name with only English letters and digits is recommended. Do not name a folder in the `%NAME%` form such as `%PATH%` (a known limitation in Chapter 15).
3. When you can see `2_메뉴열기.bat`, `kakao.cmd` and the `src` folder inside the folder, you are ready.
4. There is no installer, no sign-up and no login.

### How to update

There is no automatic update. `kakao update` only tells you how to change versions; it downloads and runs nothing. If you receive a new folder, run `2_메뉴열기.bat` in that folder. If you got the repository with `gh repo clone`, you can run `git pull` inside that folder to bring it up to date. With the default settings, settings, consent and records are stored not in the program folder but in `%LOCALAPPDATA%\KakaoKit`, so they remain even if you replace the program folder. If you pointed the environment variable `KAKAO_KIT_HOME` inside the program folder, move that data elsewhere before you delete the old folder. To see whether what you received is the latest, check the document date and the number of tests at the top of this document. Checked on 2026-12-26, after `v1.11.5` was published (for the newest version now, look at the Releases page on GitHub): the Releases page on GitHub has the pre-release `v1.11.6` (2026-12-27) as the newest one (the earlier `v1.11.5` (2026-12-26), `v1.11.4` (2026-12-24), `v1.11.3` (2026-12-23), `v1.11.2` (2026-12-23), `v1.11.1` (2026-12-23), `v1.11.0` (2026-12-23), `v1.10.29` (2026-12-21), `v1.10.28` (2026-12-21), `v1.10.27` (2026-12-20), `v1.10.26` (2026-12-20), `v1.10.25` (2026-12-20), `v1.10.24` (2026-12-20), `v1.10.23` (2026-12-19), `v1.10.22` (2026-12-19), `v1.10.21` (2026-12-19), `v1.10.20` (2026-12-19), `v1.10.19` (2026-12-19), `v1.10.18` (2026-12-19), `v1.10.17` (2026-12-19), `v1.10.16` (2026-12-19), `v1.10.15`, `v1.10.14`, `v1.10.13`, `v1.10.12`, `v1.10.11`, `v1.10.10`, `v1.10.9` and `v1.10.8` were published on 2026-12-18, `v1.10.7`, `v1.10.6`, `v1.10.5`, `v1.10.4`, `v1.10.3`, `v1.10.2` and `v1.10.1` were published on 2026-12-17, `v1.10.0`, `v1.9.0`, `v1.8.0`, `v1.7.0`, `v1.6.0`, `v1.5.0`, `v1.4.0` and `v1.3.0` on 2026-12-16, and `v1.2.1`, `v1.2.0` and `v1.1.0` on 2026-12-15). The tag shows which `main` it was made from. Changes made to `main` after that are not in it until a new pre-release is made. The earlier pre-release `v1.0.0` is no longer updated and its tag is no longer moved. What changed in each version is in [CHANGELOG.en.md](../../../CHANGELOG.en.md) (written in English).

### How to uninstall

**Step 1 (remove the program):** first look at the global registration with `kakao path status`. If you ever registered with `1_처음한번_등록.bat` or `kakao path add --human`, remove that PATH line with `3_등록취소.bat` (or `kakao path remove --human`) **before deleting the kit folder**. Then delete the kit folder. Nothing is registered in desktop shortcuts, the Start menu or the task scheduler, and the registry and PATH change only when a person opens `1_처음한번_등록.bat` (checked by searching the code). If you deleted the folder without removing the line, a harmless PATH line pointing to a folder that no longer exists is left, and the `3_등록취소.bat` of a freshly downloaded kit reads the same record and can remove it. If you changed folders and carried the registration over with the `1_처음한번_등록.bat` of the new folder, the old folder's line has already left PATH, so there is nothing to remove for the old folder.

**Step 2 (remove my data, optional):** if you have ever given consent, added a room or run commands, settings and records **remain** in the `%LOCALAPPDATA%\KakaoKit` folder. It contains room names, and the `exports` and `verify` folders may contain files with chat content. To remove only what the kit created, **before Step 1** preview with `.\kakao.cmd uninstall` and remove with `.\kakao.cmd uninstall --human` (Chapter 8). If you do not want to use the command, check what is inside and delete it yourself. If you used the environment variable `KAKAO_KIT_HOME`, check that folder. In no case does the kit touch the KakaoTalk app or KakaoTalk's chat data.
