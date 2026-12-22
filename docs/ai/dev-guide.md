# 카카오 키트 개발·시험 상세 안내

`AGENTS.md`의 핵심 개발 규칙을 보조하는 실행 예시와 세부 절차입니다.

## 시험 실행 예시

저장소 루트에서 시험 전용 PowerShell 5.1 창을 열고 아래 예시처럼 실행합니다. `-Name`에는 시험 파일 이름에서 `.Tests.ps1`을 뺀 값을 넣습니다.

```powershell
$env:KAKAO_E2E = '0'
$env:KAKAO_KIT_HOME = Join-Path $env:TEMP ([guid]::NewGuid().ToString('N'))
.\tools\Write-Bom.ps1 -All
.\tools\Build-Readme.ps1 -Check
.\tools\Test-All.ps1 -Name Readme
```

- 전체 시험(`powershell.exe -NoProfile -Sta -File .\tools\Test-All.ps1`)과 `-Name Clip`은 실제 클립보드를 사용합니다. 사용자가 시험을 허락한 경우에만 한 담당자가 단독으로 실행합니다.
- 실패하면 원인을 먼저 확인하고, 통과·실패·건너뜀 수와 실행하지 못한 범위를 구분해 보고합니다.
- 건너뜀의 기준선은 0 입니다. 건너뜀이 있으면 `Test-All.ps1` 이 `경고: 건너뜀 N: 통과로 세지 않음` 한 줄을 더 보여 주며(종료 코드는 그대로), 건너뜀은 통과로 세지 않고 이유와 함께 보고합니다.

## 카카오톡·사용자 데이터 보호 세부

- `src/lib/Send.ps1`의 `SendReadyApproved`는 `$true`(2026-12-15 사용자 승인)입니다. 이 값을 바꾸지 않습니다. 실행 중에 값을 덮어쓰거나 다른 방식으로 보내기 잠금을 우회하지 않습니다.
- 실물 확인은 사람이 별도로 승인하고 직접 참여하는 라운드로 분리합니다. 사용자가 혼자 있는 시험 방에서 해당 라운드의 ‘60초 시작’ 지시 한 번에 한 번만 진행하며, 자동 재시도나 전송은 허용되지 않습니다.
- `%LOCALAPPDATA%\KakaoKit`을 읽거나 쓰지 않고 대화 사본을 열지 않습니다. 시험은 가짜 데이터와 임시 `KAKAO_KIT_HOME`을 씁니다.

## 커밋·PR·검토 절차

- `git diff --check`로 확인하고 변경할 파일만 이름으로 지정해 추가합니다(`git add -A`, `git add .` 금지).
- 작성자는 GitHub noreply 주소를 쓰고, 커밋 메시지는 BOM 없는 UTF-8 파일로 준비해 `git commit -F`로 읽어 들입니다.
- 작업 가지에만 올리고 `main`을 대상으로 초안 PR을 만듭니다. 변경 범위와 시험 결과를 적습니다. 직접 `main`에 올리거나 강제로 푸시하지 않습니다.
- 병합과 릴리스는 별도 배정이 필요합니다. 병합 전에는 전체 시험 통과와 독립 검토 승인을 확인합니다.