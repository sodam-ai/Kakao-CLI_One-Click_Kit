@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "errorlevel="
set "kitExit=3"
chcp 65001 >nul
echo.
echo   이름이 바뀌었습니다: 1_처음한번_등록.bat
echo   이 파일은 새 이름 파일을 대신 부릅니다. 앞으로는 1_처음한번_등록.bat 을 여세요.
echo.
rem 경로를 call 에 넘기면 폴더 이름의 ^ 와 % 가 한 번 더 해석되어 조용히 실패한다. 이 폴더로 들어간 뒤 고정 상대 경로로 한 번만 부른다.
rem 이 파일에는 PATH·동의 코드가 없다: 새 파일이 모두 한다.
pushd "%~dp0" 2>nul || goto :failed
if not exist ".\1_처음한번_등록.bat" goto :failed_popd
call .\1_처음한번_등록.bat
set "kitExit=%errorlevel%"
popd
exit /b %kitExit%

:failed_popd
popd
:failed
echo.
echo   실행하지 못했습니다. 압축을 완전히 풀었는지, 폴더 안에 1_처음한번_등록.bat 가 있는지 확인해 주세요.
pause >nul
exit /b %kitExit%
