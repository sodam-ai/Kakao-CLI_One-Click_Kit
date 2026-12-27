<a id="files"></a>
## 13. Where files and documents are

### Folder structure

```text
(kit folder)
├─ README.md                        Korean guide
├─ README.en.md                     English guide (this document)
├─ CHANGELOG.md                     What changed in each version, in plain words (in Korean)
├─ CHANGELOG.en.md                  the changelog in English
├─ THIRD_PARTY_NOTICES.md           third-party notices
├─ AGENTS.md                        Safety, testing and commit rules for AI agents
├─ LICENSE                          full text of the Apache License 2.0 (owner: SoDam AI Studio)
├─ .gitignore, .gitattributes       files Git does not upload, and line-ending rules
├─ 1_처음한번_등록.bat                    file for the first time only: adds the kit folder to your account's PATH (by a person, no administrator rights, one usage consent the first time)
├─ 2_메뉴열기.bat                       file for every day: version check, then menu or consent instructions
├─ 3_등록취소.bat                       file to undo the registration: removes only the PATH line that 1_처음한번_등록.bat added (clears only a leftover move mark if there is one)
├─ 설치.bat                           old name: shows a notice that the name changed, then calls the new file
├─ 시작.bat                           old name: shows a notice that the name changed, then calls the new file
├─ 되돌리기.bat                         old name: shows a notice that the name changed, then calls the new file
├─ kakao.cmd                        command-line entry point
├─ src
│  ├─ kakao.ps1                     command router
│  └─ lib                           parts (table in Chapter 11)
├─ config
│  └─ verified-versions.json        list of KakaoTalk versions that were tested
├─ tests                            automated tests (fixtures hold a fake chat file)
├─ tools
│  ├─ Test-All.ps1                  test runner
│  ├─ Get-KitSkipWarning.ps1        reports tests that were skipped
│  ├─ Write-Bom.ps1                 file encoding fixer
│  ├─ Build-Readme.ps1              tool that makes the html of the guide chapters in docs\guide
│  ├─ Precheck-Export.ps1           read-only check, run by hand before the first export, that says whether it is safe to run now
│  └─ Probe-SaveDialog.ps1          read-only check of which window owns a save window (opened by hand)
├─ docs                             design document, plan, research notes, check-round procedures, start-file rules (mostly "preserved records" since 2026-12-11)
├─ tasks                            task checklist and progress record ("preserved record" since 2026-12-11)
├─ CHECKPOINT.md                    notes for picking development up again (only on the development PC, not uploaded to Git)
└─ .remember, .sodam-re, .omc etc.  folders made by other development tools (unrelated to the kit, not uploaded to Git)
```

### Where the documents are

| Document | Location | Content |
|---|---|---|
| Guide (Korean) | [README.md](../../../README.md) | The Korean guide. The chapters (md and html) are in `docs/guide/ko`. |
| Guide (English, this document) | [README.en.md](../../../README.en.md) | The English guide. The chapters (md and html) are in `docs/guide/en`. |
| Change record | [CHANGELOG.md](../../../CHANGELOG.en.md) | What changed in each version, in plain words (in Korean, newest first). A shorter summary than Chapter 14 of this guide. |
| AI agent instructions | [AGENTS.md](../../../AGENTS.md) | Safety rules and testing and commit procedures for AI agents to read before editing the kit (in Korean). |
| License | [LICENSE](../../../LICENSE) | Full text of the Apache License 2.0 (owner: SoDam AI Studio) |
| Design document | [docs/superpowers/specs/2026-10-27-kakao-kit-design.md](../../../docs/superpowers/specs/2026-10-27-kakao-kit-design.md) | Current command structure and safety checks, followed by the preserved design record (in Korean) |
| Implementation plan | [docs/superpowers/plans/2026-10-27-kakao-kit-plan.md](../../../docs/superpowers/plans/2026-10-27-kakao-kit-plan.md) | The 13-step work plan and test criteria (written in Korean; preserved record) |
| Research notes | [docs/spike-notes.md](../../../docs/spike-notes.md) | Facts checked directly on this PC (Korean text corruption, window structure, etc.) (preserved record) |
| Task checklist | [tasks/todo.md](../../../tasks/todo.md) | Check items for each step (preserved record) |
| Progress record | [tasks/progress.md](../../../tasks/progress.md) | The result of each step and the record of judgments and decisions (preserved record) |
| Check-round procedure | [docs/human-rounds-s6a-m8.md](../../../docs/human-rounds-s6a-m8.md) | The steps a person follows together with the assistant in front of KakaoTalk (input-box measurement, M8) (written in Korean; preserved record) |
| Sent-post check rounds | [docs/human-rounds-verify.md](../../../docs/human-rounds-verify.md) | The order of the rounds that check the sent-post verification (VerifySent) (written in Korean; preserved record) |
| Start-file rules | [docs/launcher-interface.md](../../../docs/launcher-interface.md) | What the start file (2_메뉴열기.bat) must know when it calls kakao.cmd (read-only note; the code and tests are the source of truth; written in Korean) |

**What "preserved record" means:** on 2026-12-11 a "preserved record" notice was added at the top of the seven documents in the table above (design document, implementation plan, research notes, task checklist, progress record and the two check-round documents). In the preserved sections, "now", "not yet", "next", the test counts and the command lists inside them describe that earlier time. **The current state is defined by this guide (Chapters 2 and 8), the code and the automated tests.** The design document now opens with the current command structure. The earlier sections below its preserved record heading retain their original meaning.

### Where user data is

The settings and records the kit creates are stored separately in your **user folder**, not in the program folder. Type `%LOCALAPPDATA%\KakaoKit` into the File Explorer address bar to open it.

| Location (under `%LOCALAPPDATA%\KakaoKit`) | Content | Status |
|---|---|---|
| `config.json` | Allowed room list, permissions, consent time | ✅ created when you use `consent` or `rooms` |
| `logs\kakao.log` (and `.1`-`.3`) | Work records (no message body) | ✅ may be created when you use commands. Since 1.11.7, nothing is written, moved or deleted when there is a link or it cannot be checked |
| `exports\` | Kept chat files (one folder per room) | ✅ created when you use `kakao export` or `kakao import` |
| `state\send-state.json` | Sending gaps, attempt numbers, text fingerprints (no body, no room name) | created when something is really sent (`--dry-run` does not create it). Since 1.11.7, a send is refused beforehand when there is a link or it cannot be checked |
| `state\send-unresolved.json` | Marks of sends with an unconfirmed outcome (room fingerprint, no body, no room name) | created when something is really sent. An entry is removed after a confirmed result has been shown, or by `send resolve`. Since 1.11.7, a send is refused beforehand when there is a link or it cannot be checked |
| `verify\` | Temporary export file (**contains chat content**, deleted after reading) | created briefly during `kakao export` and then deleted; it can remain if the work is force-stopped |
| `manifest.json` | Only the category names of what the kit newly created (`config`, `logs`, `send-state`, `send-unresolved`, `verify`, `export:` followed by 12 hash characters) and whether the kit made the data folder. No paths, no room names. Things that existed before this record are not listed | ✅ written. The `uninstall` preview and `uninstall --human` read this list |

**Registry (only if you registered globally):** not a file but `HKCU\Software\KakaoKit`, which holds `PathEntry` (the added folder), `PathRegistrationId` (a new identifier made at each registration), `PathOriginalValue` and `PathOriginalKind` (the PATH value and type before the change), `RegisteredAt`, `KitVersion` and, after removal, `PathRemovedAt`. Only while it carries a registration over to another folder does it also write, as the `변경 예정` mark, `PathPendingOld` and `PathPendingNew` (the old and new folder), `PathPendingBefore` and `PathPendingAfter` (the PATH value before and after), `PathPendingKind`, `PathPendingId` and `PathPendingStage` (the step mark, written last and cleared first). The `Path` value under your account's `HKCU\Environment` also grows by one line. `uninstall --human` does not remove them (use `3_등록취소.bat`).
