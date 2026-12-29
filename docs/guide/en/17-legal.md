<a id="legal"></a>
## 17. Legal, copyright, license and commercial use

> **Please read this first.** This chapter is a summary of general information for **reference only** and does not guarantee legal effect. Responsibility for use rests with **the user.** For anything that needs a firm answer (commercial use, distribution, publication, interpreting the terms, etc.), always check with a lawyer.

### 17.1 Relationship with Kakao and trademarks

- "KakaoTalk" and "Kakao" are service names or trademarks of Kakao Corp.
- This project was **not** made, sponsored, approved or endorsed by Kakao. There is no partnership either.
- The name is used only to tell which program this tool is meant to be used with. If the trademark holder asks, the name may have to be changed.
- The Apache License 2.0 does not grant trademark rights. Using the names "KakaoTalk" and "Kakao", or the name "SoDam AI Studio", as a product name or in advertising is not something this license permits (license section 6).

### 17.2 Kakao's terms of service and operating policy

- At development time (2026-10-27), it was confirmed that article 2.2 of the KakaoTalk terms installed on this PC (`EULA_ko.txt` in the install folder) forbids reverse engineering, decompiling and disassembling. That is why this kit decided not to use such methods. KakaoTalk was automatically updated several times after that, and on 2026-12-10 the same file of the now-installed 26.10.0.5364 was checked again: article 2.2 says the same.
- On 2026-12-10 four original texts on Kakao's website were read: the [Kakao integrated service terms](https://www.kakao.com/policy/terms?type=ts) (in force from 2026-09-30; they state that they apply to services that use the "Kakao" brand, such as KakaoTalk), the [Kakao Account terms](https://www.kakao.com/policy/terms) (in force from 2026-09-30), [Kakao's operating policy](https://www.kakao.com/policy/oppolicy), and the page [Using the service by methods KakaoTalk does not allow](https://talksafety.kakao.com/policy/stability/abnormalusage) of KakaoTalk's operating policy. No clause dealing directly with programs that press keys on the screen for you was found (including a search for the words "자동" (automatic) and "매크로" (macro); "매크로" appears once in KakaoTalk's operating policy, as an example of a program that abuses KakaoTalk's protocols or APIs). The sentences below may relate to this kit. Text in quotation marks is a close translation of the original sentence and the rest is a shortened summary; the Korean original is what counts. How they apply to this kit has not been settled.
  - Integrated service terms, article 12 (1) item 11 (article 12 (1) item 8 of the Kakao Account terms says the same): forbids copying, modifying or distributing the service or its software without the company's consent, and copying, taking apart, imitating or changing the service, "such as by reverse engineering the software or trying to extract the source code". This kit uses no such method.
  - Item 13 of the same paragraph (article 12 (1) item 10 of the Kakao Account terms is the same sentence with "members" instead of "users"): forbids "collecting, storing or disclosing the personal information of other users". Whether keeping a chat you took part in on your own PC through KakaoTalk's chat export counts as this **could not be confirmed.**
  - Item 2 of the same paragraph: forbids "copying or circulating, or using commercially, without the company's prior approval, information obtained by using the company's service information". This may relate to handing exported chats to others or using them for profit. Whether merely keeping them on your own PC counts as this **could not be confirmed.**
  - Item 10 of the same paragraph: forbids "sending information that obstructs or may obstruct the stable operation of the integrated services, and sending advertising information or spam mail against the recipient's explicit refusal to receive it or without the recipient's explicit consent". Article 12 (1) item 7 of the Kakao Account terms is similar but lacks the part "without the recipient's explicit consent".
  - Paragraphs (6) and (7) of the same article: if you do not keep the laws, terms or policies, the company may investigate the violation, delete posts, suspend your account or service use for a while or for good, or limit signing up again, and may restrict accounts that seriously obstruct stable operation. Restrictions are in principle stepped up from temporary to permanent, but clear illegal acts or urgent infringements of rights may be restricted "immediately and permanently". Article 12 (3) of the Kakao Account terms has content similar to paragraph (6).
  - KakaoTalk's operating policy: it says that "when use by a method KakaoTalk does not allow is confirmed through analysis of the user's service usage environment and usage patterns, etc." it "may immediately restrict use of the whole KakaoTalk service temporarily or permanently". The examples it gives include reverse engineering the program code, calling KakaoTalk's protocols or APIs improperly with programs that are not allowed, and making and spreading such programs (bots, macros, websites, etc.). This kit does not call KakaoTalk's protocols or APIs and works by pressing the keys a person would press, but whether this way of working counts as "a method KakaoTalk does not allow" **could not be confirmed.**
  - Kakao's operating policy: it says that "even matters not specifically covered by the operating policy" may lead to restricted use if they harm a sound service environment or inconvenience other users, and that protective measures may be taken "when a special usage environment or usage pattern is detected" that may violate the terms or the operating policy. It cannot be ruled out that the kit's automatic input is detected as such a usage pattern.
  - The activities forbidden by the same operating policy also include "obstructing the normal operation of the service, such as by using the service by malicious methods the company does not allow" and "posting the same content repeatedly in the same individual service or in several individual services".
  - KakaoTalk-related documents other than these four and the terms in the install folder (`EULA_ko.txt`), for example the location information terms and the privacy policy, were not read this time.
- So it cannot be said for certain whether using this tool goes against the terms or the operating policy, and there is a possibility of restrictions on the KakaoTalk account (a warning, a temporary suspension, a permanent restriction, etc.). However, in the Kakao Developers forum on 2026-09-30, a reply to a question about commercializing an open-chat management app that reads the screen automatically and presses KakaoTalk buttons said that the operating policy prohibits "the kind of use you describe". It could not be confirmed whether the person who replied works for Kakao or whether the reply applies as is to this tool (personal use, on my own computer, in a room where I am alone), but treat it as a real possibility that it conflicts and do not rule out the risk.
- Terms and policies can change. Before using the tool, check the latest terms and operating policy yourself.
- This kit is meant for **personal use only** (user decision, 2026-10-30). Knowing the risk above, it is used only with my own account on my own computer, and at that time it was decided not to distribute it to others, turn it into a public repository or officially release it, and that a lawyer should be consulted first before any publishing or distribution. Today the repository is public and pre-releases are distributed (keeping it public is the user's decision of 2026-12-16). No formal release has been made. A lawyer must be consulted before any future publishing or distribution; that consultation has not happened yet (for reference only, with no legal effect).
- The kit's risk-reducing measures (only allowed rooms, no bulk sending, a 2-second gap, human-hand detection) lower the risk but do not remove it.

### 17.3 Copyright and license

- This project is provided under the **Apache License 2.0** (Apache License, Version 2.0, January 2004, the latest version). The full text is in the [LICENSE](../../../LICENSE) file at the top of the repository. On 2026-12-10 it was compared line by line with [the official text of the Apache Software Foundation (www.apache.org)](https://www.apache.org/licenses/LICENSE-2.0) and found to be the same except for the one copyright line that the original leaves to be filled in (`Copyright [yyyy] [name of copyright owner]`).
- The SPDX identifier (the short international standard name of a license) is `Apache-2.0`. This project uses version 2.0. No "later versions too (or-later)" marking like GPL's has been added.
- Copyright holder (owner): **SoDam AI Studio** (`Copyright 2026 SoDam AI Studio`). No personal name or contact is written in this document.
- What the license permits: use, copying, modification, making derivative works, distribution and commercial use. These conditions must be kept: ① hand over a copy of `LICENSE` with it, ② do not remove the copyright, patent, trademark and attribution notices, ③ mark the files you changed with a prominent notice that you changed them (license section 4). This repository has no `NOTICE` file.
- Patents: a person who contributes to this project grants permission to use the patents contained in their contribution, and if someone files a patent lawsuit over this software, that person's patent license ends (license section 3).
- No warranty: the software is provided "AS IS" with no warranty of any kind, and liability for damage caused by using it is limited (license sections 7 and 8). This permission does not permit or waive Kakao's terms, trademarks or the personal-information laws.
- It covers: the code, the documents (including this guide), the design document and plan, and the test materials (fake chats that are synthetic, not real conversations) — all of it. The repository is public now, and whether it stays public is decided by the owner, separately from the license.

### 17.4 Parts made with the help of AI

A large part of this project's code and documents was written and reviewed with the help of AI (Claude). A person set the requirements and checked the results. Whether copyright arises in what an AI made, and if so who owns it, differs by country and situation, and some parts are still unsettled. So this document does not claim that "copyright certainly exists." The permission of the Apache License 2.0 is given within the scope of the rights that SoDam AI Studio actually holds. Before outside distribution or sale, expert confirmation is needed, and also check whether the terms of the AI service you used contain conditions for using its output.

### 17.5 Third-party components

| Component | Made by | Included in this project? | Terms |
|---|---|---|---|
| Windows PowerShell 5.1, .NET Framework, Windows features (sending key input, etc.) | Microsoft | No (part of Windows) | Windows license. Not redistributed. |
| Pester 3.4.0 (test tool) | The Pester project | No (the copy built into Windows is used) | Apache License 2.0 (confirmed from the wording of the installed LICENSE file). Used only when testing, not redistributed. |
| Git, GitHub CLI (`gh`) | Each project | No (installed separately by developers when needed, optional) | The license of each tool. It is not included in the kit or redistributed. |
| KakaoTalk PC | Kakao Corp. | No (installed separately by the user) | Kakao's terms of service |
| The open-source kakaocli for macOS | That project | No | Used only as a reference; no code was used. |
| External code, libraries, fonts, images, icons, tracking scripts | None | None | The document (HTML) also works as a single file without external files (checked by a test). |
| PSScriptAnalyzer 1.24.0 (code checking tool) | Microsoft | No (downloaded only to a temporary folder for the check of 2026-11-29) | The license of that tool. It is not included in the kit or redistributed. |
| Test chat file | This project | Yes (`tests\fixtures`) | Same as 17.3 above. It is synthetic data, not a real conversation. |

### 17.6 Commercial use (strict standard)

**The Apache License 2.0 permits commercial use.** Uses like the following are also permitted by the license if you keep the conditions of 17.3 (keep the copy of the license and the copyright notices, mark your changes).

**However, the policy of this project's owner is narrower than the license.** On 2026-10-30 the owner decided to use it for personal use only, and at that time not to publish it, officially distribute it, give it to others or use it commercially (doing any of that needs a lawyer's check first). Today the repository is public and pre-releases are distributed (the decision of 2026-12-16 to keep it public). There is no formal release and no commercial use. A lawyer's check is required before any future publishing or distribution, and it has not happened yet. What follows explains what the license permits legally; it does not mean that the owner will use it that way.

- Selling it, subscriptions, or including it in a paid service or product
- Using it to send advertising or promotional messages or customer-service messages in bulk
- Putting it into a company's or shop's business systems
- Including it in consulting deliverables or handed-over products, or installing it for a fee

But even when the license permits it, there are things you **must check separately.** The license neither permits nor waives them.

1. Kakao's terms of service and operating policy (17.2): automation for profit carries a higher risk of account sanctions. Article 12 (1) item 10 of the Kakao integrated service terms forbids sending advertising information against a recipient's explicit refusal or without the recipient's explicit consent, and item 2 of the same paragraph forbids using information obtained from the service commercially without the company's prior approval.
2. Laws on personal-information protection, such as the Personal Information Protection Act (개인정보 보호법): because it processes the personal information of the people you chat with, you must check the rules on purpose of collection, consent, retention period and provision to third parties. When this law applies needs an expert's check.
3. Article 50 of the Act on Promotion of Information and Communications Network Utilization and Information Protection (정보통신망 이용촉진 및 정보보호 등에 관한 법률; restriction on sending advertising information for profit): to send advertising information for profit by electronic means, the recipient's explicit prior consent is needed in principle, separate prior consent is needed between 9 p.m. and 8 a.m. the next day, and nothing may be sent after the recipient refuses or withdraws consent (there are exceptions). There are other duties as well, such as stating the sender's name and contact details and how to refuse in the advertisement (paragraphs (4) to (8) of the same article). The text in force was checked on 2026-12-10, and the original law can be read at [the Korean Law Information Center (www.law.go.kr)](https://www.law.go.kr/).
4. Trademarks and names: the Apache License 2.0 grants no trademark rights. To use the names "KakaoTalk" (Kakao) and "SoDam AI Studio" as a product name or in advertising, a separate permission may be needed.

Before using it commercially, check the four points above and getting a lawyer's review is recommended. Because this project is provided without warranty and with limited liability (17.3), the risk of using it in a business is borne by the user.

### 17.7 Personal information and chat content

- Chats contain other people's personal information and creative works. Exported chat files are private, so be careful when storing and sharing them.
- Saving a chat you took part in on your own PC and handing its content to a third party (for example an AI service or another person) can be judged differently in law. Check the other person's consent and the relevant laws. See also article 12 (1) items 2 and 13 of the Kakao integrated service terms (17.2).
- The kit does not send chat content outside, but responsibility for content that the user hands over personally rests with the user.

### 17.8 What is and is not allowed (summary)

| What you want to do | Possible under the license? | The owner's policy (decided 2026-10-30) |
|---|---|---|
| Testing and using it on my own PC | Possible (use is at one's own responsibility) | Used only with the owner's own account on the owner's own computer, and tested only in a room where the owner is alone. |
| Copying the folder and handing it to someone | Possible (hand over a copy of `LICENSE` and the copyright notices with it) | Not done. Doing it needs a lawyer's check first. |
| Publishing it on the internet (GitHub, etc.) | Possible. But before that, personal identifying information such as the test room name, the author information left in the history, and the risk under Kakao's terms must be checked again. | The repository is already public. Room names, chat contents and personal information are not put into what is uploaded. |
| Modifying the code and using it | Possible (mark the changed files with a notice that they were changed) | Possible if it is for one's own use. |
| Using it commercially | Possible. The separate checks in 17.6 (terms, personal information, advertising rules, trademarks) must be kept. | Not done. Doing it needs a lawyer's check first. |
| Quoting part of the document | Possible (keep the license conditions) | Possible. |

### 17.9 When changing the license or accepting contributions (a note for the owner)

To change the license, the `LICENSE` file, this Chapter 17 and the same chapter of the Korean guide must be changed together. The rights of people who already received it under this license remain. No outside code is mixed into this project, so there is no restriction coming from third parties. When accepting contributions from outside people, unless stated otherwise, a contribution is treated as submitted under the same Apache License 2.0 terms (license section 5).

> This chapter is for reference and does not guarantee legal effect. Responsibility for use rests with the user, and a lawyer's confirmation is recommended if you need a firm answer.
