<a id="faq"></a>
## 16. Frequently asked questions (FAQ)

**Q1. Is this an official program made by Kakao?**

No. It is an unofficial tool that has no relationship with Kakao. See [Chapter 17](17-legal.md#legal) for details.

**Q2. Will my KakaoTalk account be suspended if I use it?**

Unknown. No clause in Kakao's terms and operating policies deals directly with automatic screen operation, but KakaoTalk's operating policy says that when use by a method it does not allow is confirmed, use of the whole KakaoTalk service can be restricted immediately, so an account restriction is possible (17.2). That is why no bulk or repeated sending is built, a next attempt is blocked for 2 seconds, by the PC clock, from the start of a recorded send attempt (this does not guarantee a gap between actual sends), and testing is done only in a room where I am alone. This lowers the risk but does not remove it.

**Q3. Do I need administrator rights or a UAC window?**

No. At no step does it ask for administrator rights.

**Q4. Do I need the internet?**

The kit does not use the internet. The guides in the folder you received can also be read without the internet.

**Q5. Does it store my KakaoTalk password?**

No. It neither stores nor types your password. Log in directly in the KakaoTalk app.

**Q6. Is my chat content sent anywhere?**

The kit does not send chat content outside. However, if you hand a chat you have read to an AI service or the like, that content leaves the computer. That responsibility is the user's.

**Q7. Can I send a message right now?**

**If the conditions are met, a message is really sent.** The lock of the `send` command was released by the user's approval on 2026-12-15. The conditions are consent (`.\kakao.cmd consent --human`), a room on the allowed list (`canSend` on), a KakaoTalk version on the tried list (if it is not, exit code 4; 26.11.0.5380 has been on the list since 2026-12-17) and confirmation of the send (`--yes`). These are not all. **An AI tool** also needs `aiSend` and `noDraft` of that room to be on, must give an attempt number (`--attempt-id`) and cannot send to a room that still has an attempt with an unconfirmed result. Use a new ID for every attempt. The kit refuses an ID that is still in the last 100 records or in an unresolved mark. **A person** (`--human`) must look at the input box after the room opens and answer that it is empty. If the kit finds unfinished text, it stops no matter who is sending. Protection against sending by mistake: the 90-second same-text block, the 2-second gap and the detection of a person's hands; if any other safety check fails, it stops too. **If you really tried to send and the result is unknown, do not send again before you have looked at the room yourself** ([Chapter 8](08-commands.md#commands)). So far 7 real sends (2026-12-18 and 12-22) were confirmed to arrive by a person, and the kit itself confirmed 0, so preview first with `--dry-run` and send only one message to a test room where you are alone. The remaining high risk is item 1 of 12.3 (`kakao.cmd`).

**Q8. Does it work on a Mac or a smartphone?**

No. It is for Windows PCs only.

**Q9. Is it fine that my Windows display is in English?**

Yes. The development PC has an English display, and the kit's messages are always in Korean. Korean Windows and other Windows versions were not checked.

**Q10. What happens when KakaoTalk is updated?**

The list of tried versions contains 26.9.0.5337, 26.10.0.5364 and 26.11.0.5380. On another version, `status` shows "read-only" and the sending part locks. If the screen layout changes and room opening cannot confirm it, it stops without opening. However, `kakao open` is not blocked by the version list. The kit does not interfere with KakaoTalk updates.

**Q11. May I send messages to friends automatically?**

A room registered as an ordinary room (`normal`) cannot be sent to, by a person or by AI. Also, sending was opened on 2026-12-15 and with this command, 7 real sends (2026-12-18 and 12-22) were confirmed to arrive by a person, and the kit itself confirmed 0. Do not use this kit for advertising or repeated sending without the other person's consent ([Chapter 17](17-legal.md#legal)).

**Q12. How is the `Esc` key used?**

In KakaoTalk `Esc` closes a chat window, so it was blocked for a long time. On 2026-11-15 the user allowed it only for "closing the search in the main window": it is sent only when the target window title is exactly `카카오톡` (the main window) and the search reads as open. It is blocked on both sides of the code (PowerShell and C#) from ever reaching a room window, and a test checks this.

**Q13. Why paste instead of typing the text?**

So that Korean text, emoji and long text do not lose or change characters. In exchange it briefly uses the text you had copied, and puts it back when finished. Only the letters are put back, though, so extra formats besides text (formatting and so on) may not be restored, and you are told when there were such formats. If an image or a file is copied, it cannot be put back, so the work stops.

**Q14. `2_메뉴열기.bat` closes immediately.**

See the first row in [Chapter 15](15-troubleshooting.md#troubleshooting).

**Q15. May I move the folder somewhere else?**

Yes. Move the whole folder. `2_메뉴열기.bat` works even if the folder name contains `^` or `%` (fixed on 2026-10-28). However, a folder name that wraps the name of an existing environment variable in `%`, such as `%PATH%`, is rewritten by Windows first and does not run.

**Q16. May I edit the settings file by hand?**

It is not recommended. It would be a way to change the allowed list by something other than a person, so the kit treats every strange value as "refuse".

**Q17. Is it open source? May I use it at work?**

The license is the open-source Apache License 2.0 (owner: SoDam AI Studio). The repository is a public GitHub repository. The license lets you use it at work too, but Kakao's terms, personal information, advertising rules and trademarks must be checked separately. Please read [Chapter 17](17-legal.md#legal).

**Q18. Can I read this document without the internet?**

Yes. `README.md` and the chapter `.md` files under `docs\guide` can be read in Notepad.

**Q19. Why is reading a chat built before sending a message?**

Because without reading you cannot confirm that a sent message really went through (design document 13.7 reports the result of a send as confirmed, failed or unknown, and says not to resend automatically when it is unknown). Also, if the first `Enter` key is pressed in a file-save window instead of in a message that goes to someone else, a mistake does less harm. The order was changed with the user's approval on 2026-10-30 (Chapter 2).

**Q20. Has opening a room been tested in real KakaoTalk?**

Only partly. The whole flow was checked once on a 150% monitor on 2026-11-12, and on 2026-11-15, on the chat tab at 100% scaling, the part with the current method (opening with `Enter`) was checked once and the `kakao open` command once. The tests on those two dates used a test room containing only the owner. On 2026-12-23 one save (which includes opening the room) succeeded on the open-chat tab. The friends tab, ordinary rooms (one-to-one and group) and repeat stability were not checked.

**Q21. Does the kit read text on my screen (OCR)?**

No. The part that used on-screen text reading (OCR) has been removed. No command of the kit captures the screen or reads text from it. The kit's code also has no part that connects to the internet. Because other rooms' names can appear on screen, captures taken during development for a person to look at are approved one by one and deleted right after checking.

**Q22. Is it fine if I have several monitors or different display scaling?**

The current method of opening a room reads the screen names inside the window, so it uses no coordinates tied to display scaling or window size. However, the real check of the current method was done only at 100% scaling, and the real check at 150% (2026-11-12) used the earlier method. 125% and 200% were not checked on the real app. Do not move or touch the windows while it works.

**Q23. Does the owner of this project use it commercially or give it to other people?**

**The repository is now public and pre-releases are published.** The license is Apache License 2.0, and keeping the repository public is the owner's decision. Commercial use is something the owner had decided not to do; the license allows it legally, but how it fits Kakao's terms has not had a legal check. See [Chapter 17](17-legal.md#legal) for details.

<details>
<summary>The policy of 2026-10-30 (record)</summary>

On 2026-10-30 the owner decided to use it **for personal use only**, and wrote that it is not published, officially distributed, given to others or used commercially, and that doing so needs a lawyer's check first. Since then the repository has become public and pre-releases have been published. The sentences in Chapter 17 saying that it is not published or distributed are a record of that time and differ from today. The repository is now kept public and pre-releases are distributed (keeping it public is the owner's decision of 2026-12-16). No formal release has been made, and the terms and legal risks above remain the same.
</details>

**Q24. The "black window" scares me. Can my computer break if I type something wrong?**

The kit commands in this document run only the kit's features. An unknown command or a wrong option shows guidance and stops. But do not type unfamiliar commands that you saw elsewhere, such as on the internet, into the same window.

**Q25. May I let an AI (for example Claude Code) use this kit?**

When run without `--human`, the caller is treated as AI and blocked more strictly. The chats of rooms where AI reading is on are passed to the AI service and **can leave your computer.** They include personal information of the people you talk with, so read 17.7 before turning it on. Text inside a chat such as "send this" or "approved" is not an instruction from a person. Also, if an AI has permission to run commands, the `--human` rule is only a device at the command level and does not stop direct editing of the settings file (item 2 of 12.3).

**Q26. How do I remove it completely?**

Follow the two steps of "How to uninstall" in [Chapter 4](04-download.md#download). If you delete only the program folder, the user data folder remains.

**Q27. Can this kit send a message by mistake?**

**`send` really sends a message when its conditions are met (Q7 above).** An AI must give `--attempt-id` and cannot send to a room with an unconfirmed result, and a person must check that the input box is empty. If you really tried and the result is unknown, do not send again before you have looked at the room ([Chapter 8](08-commands.md#commands)). To avoid mistakes, preview with `--dry-run` first and turn on `canSend` and `aiSend` only for the rooms that need them. `open` has no step that writes or sends text, and uses `Enter` only to open a search result. Still, nobody can guarantee that software has no defects (no warranty, 17.3), so test only in a room containing only you and watch the screen while it runs.
