# 카카오 키트 AI 작업 규칙

## 작업 범위

- 배정받은 작업만 별도 작업 폴더와 가지에서 진행한다. 기존 수정 사항을 보존하고 편집 담당은 한 명으로 둔다.
- 제안이나 검토만 요청받으면 읽기만 한다. 과거 기록과 현재 동작이 다르면 코드와 시험을 확인해 차이를 보고한다.
- `CHECKPOINT.md`는 Git 밖에서 관리하는 인수인계 기록이다. 저장소에 복사하거나 커밋하지 않는다.
- 대화 본문, 실제 방 이름, 개인 정보, 개인 경로, 비밀값을 문서·로그·커밋에 남기지 않는다.

## 카카오톡과 사용자 데이터

- `src/lib/Send.ps1`의 `SendReadyApproved`는 `$false`로 유지한다. 실행 중에 값을 덮어쓰거나 다른 방식으로 잠금을 우회하지 않는다.
- `config/verified-versions.json`을 변경하지 않는다. 안전 검사를 약화하거나 시험을 끄거나 삭제하지 않는다.
- AI는 카카오톡 창을 조작하거나 키를 보내지 않는다. 실제 `open`, `export`, `send` 실행, 외부 화면 자동화, `--human`으로 사람을 대신하는 실행도 금지한다.
- 실물 확인은 사람이 별도로 승인하고 직접 참여하는 라운드로 분리한다. 사용자가 혼자 있는 시험 방에서 해당 라운드의 ‘60초 시작’ 지시 한 번에 한 번만 진행한다. 자동 재시도나 전송은 허용되지 않는다.
- `%LOCALAPPDATA%\KakaoKit`을 읽거나 쓰지 않는다. 대화 사본을 열지 않는다. 시험은 가짜 데이터와 임시 `KAKAO_KIT_HOME`을 쓴다.

## 작성과 시험

- Windows PowerShell 5.1을 기준으로 한다. `.ps1`은 UTF-8 BOM과 LF, `.cmd`와 `.bat`는 BOM 없는 UTF-8과 CRLF로 저장한다.
- 설명서는 `README.md`와 `README.en.md`를 함께 고친 뒤 `.\tools\Build-Readme.ps1`로 두 HTML을 다시 만든다.
- 저장소 루트에서 시험 전용 PowerShell 창을 열고 아래 예시처럼 실행한다. `-Name`에는 해당 시험 파일의 이름에서 `.Tests.ps1`을 뺀 값을 넣는다.

```powershell
$env:KAKAO_E2E = '0'
$env:KAKAO_KIT_HOME = Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'))
.\tools\Write-Bom.ps1 -All
.\tools\Build-Readme.ps1 -Check
.\tools\Test-All.ps1 -Name Readme
```

- 전체 시험은 클립보드를 사용한다. 사용자가 시험을 허락한 경우에만 위 창에서 한 담당자가 단독으로 `powershell.exe -NoProfile -Sta -File .\tools\Test-All.ps1`을 실행한다.
- `-Name Clip`만 실행해도 실제 클립보드가 바뀐다. 전체 시험과 마찬가지로 사용자가 시험을 허락한 경우에만 한 담당자가 단독으로 실행한다.
- 실패하면 원인을 먼저 확인한다. 통과·실패·건너뜀 수와 실행하지 못한 범위를 구분해 보고한다.

## 커밋과 검토

- `git diff --check`로 확인하고 변경할 파일만 이름으로 지정해 추가한다. `git add -A`와 `git add .`은 금지한다.
- 작성자는 GitHub noreply 주소를 쓴다. 커밋 메시지는 BOM 없는 UTF-8 파일로 준비하고 `git commit -F`로 읽어 들인다.
- 작업 가지에만 올리고 `main`을 대상으로 초안 PR을 만든다. 변경 범위와 시험 결과를 적는다. 직접 `main`에 올리거나 강제로 푸시하지 않는다.
- 병합과 릴리스는 별도 배정이 필요하다. 병합 전에는 전체 시험 통과와 독립 검토 승인을 확인한다.
