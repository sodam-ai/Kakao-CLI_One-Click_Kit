<a id="files"></a>
## 13. 파일과 문서 위치

### 폴더 구조

```text
(키트 폴더)
├─ README.md                        한글 설명서 (이 문서)
├─ README.en.md                     영문 설명서 (English)
├─ CHANGELOG.md                     버전마다 바뀐 점을 쉬운 말로 적은 기록
├─ CHANGELOG.en.md                  CHANGELOG 의 영문판
├─ THIRD_PARTY_NOTICES.md           제3자 고지 문서
├─ AGENTS.md                        AI 작업자를 위한 안전·시험·커밋 규칙
├─ LICENSE                          Apache License 2.0 전문 (권리자: SoDam AI Studio)
├─ .gitignore, .gitattributes       Git이 올리지 않을 파일과 줄 끝 규칙
├─ 1_처음한번_등록.bat                    처음 한 번 쓰는 파일. 내 계정의 PATH 에 키트 폴더 한 줄 더하기(사람이 직접, 관리자 권한 불필요, 처음엔 사용 동의 한 번)
├─ 2_메뉴열기.bat                       평소에 쓰는 파일. 버전 확인 후 번호 메뉴 또는 동의 안내
├─ 3_등록취소.bat                       등록을 풀 때 쓰는 파일. 1_처음한번_등록.bat 이 더한 PATH 한 줄만 빼기(옮기다 멈춘 표식이 있으면 표식만 지움)
├─ 설치.bat                           옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름
├─ 시작.bat                           옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름
├─ 되돌리기.bat                         옛 이름. "이름이 바뀌었습니다" 안내 뒤 새 이름 파일을 대신 부름
├─ kakao.cmd                        명령줄 진입점
├─ src
│  ├─ kakao.ps1                     명령 분배기(라우터)
│  └─ lib                           부품 모음 (11장 표)
├─ config
│  └─ verified-versions.json        시험해 본 카카오톡 버전 목록
├─ tests                            자동 시험 (fixtures 안에는 가짜 대화 파일)
├─ tools
│  ├─ Test-All.ps1                  시험 실행기
│  ├─ Get-KitSkipWarning.ps1        시험에서 건너뛴 항목을 알려 주는 도구
│  ├─ Write-Bom.ps1                 파일 인코딩 보정기
│  ├─ Build-Readme.ps1              docs\guide 설명서 장의 html을 만드는 도구
│  ├─ Precheck-Export.ps1           export 를 처음 직접 실행하기 전에 "지금 해도 되는지"를 읽기만 해서 알려 주는 점검 도구(사람이 직접 실행)
│  └─ Probe-SaveDialog.ps1          저장 창의 주인 창을 읽기만 하는 확인 도구(사람이 직접 연 창을 봄)
├─ docs                             설계서, 계획서, 사전 조사 기록, 확인 라운드 절차서, 2_메뉴열기.bat 규약 (대부분 2026-12-11 부터 "보존 기록")
├─ tasks                            작업 체크리스트와 진행 기록 (2026-12-11 부터 "보존 기록")
├─ CHECKPOINT.md                    개발을 이어받기 위한 메모 (개발 PC에만 있고 Git에 올리지 않음)
└─ .remember, .sodam-re, .omc 등    다른 개발 도구가 만든 폴더 (키트와 무관, Git에 올리지 않음)
```

### 문서 위치

| 문서 | 위치 | 내용 |
|---|---|---|
| 설명서(이 문서) | [README.md](../../../README.md) | 한글 설명서. 장별 본문(md·html)은 `docs/guide/ko` 에 있습니다. |
| 영문 설명서 | [README.en.md](../../../README.en.md) | English guide. 장별 본문(md·html)은 `docs/guide/en` 에 있습니다. |
| 바뀐 점 기록 | [CHANGELOG.md](../../../CHANGELOG.md) | 버전마다 바뀐 점을 쉬운 말로 적었습니다(최근 것이 위). 이 설명서 14장보다 짧게 요약한 것입니다. |
| AI 작업 규칙 | [AGENTS.md](../../../AGENTS.md) | AI가 키트를 수정하기 전에 읽는 안전 수칙과 시험·커밋 절차입니다. |
| 라이선스 | [LICENSE](../../../LICENSE) | Apache License 2.0 전문 (권리자: SoDam AI Studio) |
| 설계서 | [docs/superpowers/specs/2026-10-27-kakao-kit-design.md](../../../docs/superpowers/specs/2026-10-27-kakao-kit-design.md) | 현재 명령 구조와 안전 검사, 이전 설계의 보존 기록 |
| 구현 계획서 | [docs/superpowers/plans/2026-10-27-kakao-kit-plan.md](../../../docs/superpowers/plans/2026-10-27-kakao-kit-plan.md) | 13단계 작업 계획과 시험 기준 (보존 기록) |
| 사전 조사 기록 | [docs/spike-notes.md](../../../docs/spike-notes.md) | 이 PC에서 직접 확인한 사실(한글 깨짐, 창 구조 등) (보존 기록) |
| 작업 체크리스트 | [tasks/todo.md](../../../tasks/todo.md) | 단계별 체크 항목 (보존 기록) |
| 진행 기록 | [tasks/progress.md](../../../tasks/progress.md) | 각 단계의 결과와 판단·결정 기록 (보존 기록) |
| 확인 라운드 절차서 | [docs/human-rounds-s6a-m8.md](../../../docs/human-rounds-s6a-m8.md) | 사람이 카카오톡 앞에서 함께 하는 확인 절차(입력란 측정·M8) (보존 기록) |
| 보낸 글 확인 라운드 순서 | [docs/human-rounds-verify.md](../../../docs/human-rounds-verify.md) | 보낸 글 확인(VerifySent) 라운드의 순서 (보존 기록) |
| 2_메뉴열기.bat 규약 | [docs/launcher-interface.md](../../../docs/launcher-interface.md) | 2_메뉴열기.bat 이 kakao.cmd 를 부를 때 알아야 할 규칙(읽기 전용 안내, 정본은 코드와 시험) |

**"보존 기록"이란:** 2026-12-11 에 위 표의 문서 7개(설계서·구현 계획서·사전 조사 기록·작업 체크리스트·진행 기록·확인 라운드 문서 2개) 맨 위에 "보존 기록" 안내를 달았습니다. 보존한 부분에 있는 "지금"·"아직"·"다음"이라는 말과 시험 개수, 명령 목록은 그 당시 기준입니다. **현재 상태는 이 설명서(2장·8장)와 코드·자동 시험이 기준입니다.** 설계서 맨 앞에는 현재 명령 구조를 추가했습니다. 설계서의 "보존 기록" 아래부터는 당시 내용입니다.

### 사용자 데이터 위치

키트가 만드는 설정과 기록은 프로그램 폴더가 아니라 **사용자 폴더**에 따로 저장됩니다. 탐색기 주소 칸에 `%LOCALAPPDATA%\KakaoKit` 을 입력하면 열립니다.

| 위치 (`%LOCALAPPDATA%\KakaoKit` 아래) | 내용 | 상태 |
|---|---|---|
| `config.json` | 허용 방 목록, 권한, 동의 시각 | ✅ `consent`·`rooms` 를 쓰면 만들어짐 |
| `logs\kakao.log` (그리고 `.1`~`.3`) | 작업 기록 (본문 없음) | ✅ 명령을 쓰면 만들어질 수 있음 1.11.7 부터는 링크가 있거나 확인하지 못하면 쓰기·이동·삭제를 하지 않습니다 |
| `exports\` | 보관한 대화 파일 (방마다 폴더) | ✅ `kakao export` 나 `kakao import` 를 쓰면 생깁니다 |
| `state\send-state.json` | 보내기 간격·시도 번호·글 지문 (본문·방 이름 없음) | 보내기를 실제로 하면 만들어짐(`--dry-run` 은 만들지 않음). 1.11.7 부터는 링크가 있거나 확인하지 못하면 보내기 전에 거절 |
| `state\send-unresolved.json` | 결과가 확인되지 않은 보내기 표시 (방 지문, 본문·방 이름 없음) | 보내기를 실제로 하면 만들어짐. 확인됨 결과를 낸 뒤나 `send resolve` 로 항목이 지워짐. 1.11.7 부터는 링크가 있거나 확인하지 못하면 보내기 전에 거절 |
| `verify\` | 임시 내보내기 파일 (**대화 내용 포함**, 읽은 뒤 삭제) | `kakao export` 중에 잠깐 만들어지고 지워짐. 강제로 끝내면 남을 수 있음 |
| `manifest.json` | 키트가 새로 만든 것의 분류 이름(`config`·`logs`·`send-state`·`send-unresolved`·`verify`·`export:` 뒤 해시 12자리)과 데이터 폴더를 키트가 만들었는지만 적음. 경로·방 이름 없음. 이 기록이 생기기 전에 있던 것은 적지 않음 | ✅ 적습니다. 이 목록은 `uninstall` 미리보기와 `uninstall --human` 이 읽습니다 |

**레지스트리(전역 등록을 한 경우에만):** 파일이 아니라 `HKCU\Software\KakaoKit` 에 `PathEntry`(더한 폴더), `PathRegistrationId`(등록마다 새로 만드는 식별자), `PathOriginalValue`·`PathOriginalKind`(바꾸기 전 PATH 값과 종류), `RegisteredAt`, `KitVersion`, 풀었을 때 `PathRemovedAt` 를 적습니다. 다른 폴더로 등록을 이어 주는 도중에만 `PathPendingOld`·`PathPendingNew`(옛·새 폴더), `PathPendingBefore`·`PathPendingAfter`(바꾸기 전·후 PATH 값), `PathPendingKind`, `PathPendingId`, `PathPendingStage`(단계 표식, 마지막에 쓰고 맨 먼저 지움)를 `변경 예정` 표식으로 임시로 더 적습니다. 내 계정의 `HKCU\Environment` 의 `Path` 도 한 줄 늘어납니다. `uninstall --human` 은 이것을 지우지 않습니다(`3_등록취소.bat` 사용).
