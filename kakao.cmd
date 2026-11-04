@echo off
setlocal
rem Remember the console code page and put it back at the end (D-04). Keep this comment ASCII: it is parsed before chcp 65001.
set "KK_CP="
for /f "tokens=2 delims=:" %%a in ('chcp') do set "KK_CP=%%a"
if defined KK_CP set "KK_CP=%KK_CP: =%"
chcp 65001 >nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0src\kakao.ps1" %*
set "KK_RC=%errorlevel%"
if defined KK_CP chcp %KK_CP% >nul
exit /b %KK_RC%
