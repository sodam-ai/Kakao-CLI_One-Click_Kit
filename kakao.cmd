@echo off
setlocal
set "errorlevel="
chcp 65001 >nul
rem errorlevel 이라는 이름의 환경 변수가 있으면 cmd 가 진짜 종료 코드 대신 그 값을 쓴다. 그래서 먼저 지운다(setlocal 이라 호출한 쪽 변수는 끝나면 그대로 돌아온다).
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\kakao.ps1" %*
exit /b %errorlevel%
