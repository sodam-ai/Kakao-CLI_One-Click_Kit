@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "errorlevel="
set "kitExit=3"
chcp 65001 >nul
title 카카오톡 키트
echo.
echo   카카오톡 키트 (Kakao Kit)
echo   이 파일은 번호 메뉴를 엽니다. 평소에 쓰세요.
echo.
rem call "%~dp0kakao.cmd" 처럼 경로를 call 에 넘기면 폴더 이름의 ^ 와 % 가 한 번 더 해석되어 조용히 실패한다.
rem 그래서 이 폴더로 들어간 뒤 특수 글자가 없는 상대 경로(.\kakao.cmd)를 부른다.
pushd "%~dp0" 2>nul || goto :failed
if not exist ".\kakao.cmd" goto :failed_popd
rem 음수도 실패다. popd와 pause 전에 실제 종료 코드를 보관한다.
rem 설치 파일이 빠지면 PowerShell 오류에 전체 경로가 나오므로 아래의 고정 안내만 쓴다.
call .\kakao.cmd version 2>nul
set "kitExit=%errorlevel%"
if not "%kitExit%"=="0" goto :failed_popd
call .\kakao.cmd menu
set "kitExit=%errorlevel%"
popd
goto :done

:failed_popd
popd
:failed
echo.
echo   실행하지 못했습니다. 압축을 완전히 풀었는지, 폴더 안에 kakao.cmd 와 src 폴더가 있는지 확인해 주세요.

:done
echo.
echo   아무 키나 누르면 닫힙니다.
pause >nul
exit /b %kitExit%
