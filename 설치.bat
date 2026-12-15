@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "errorlevel="
set "kitExit=3"
chcp 65001 >nul
title 카카오톡 키트 - 전역 등록
echo.
echo   카카오톡 키트 (Kakao Kit) - 전역 등록
echo.
echo   이 폴더를 내 계정의 PATH 에 한 줄 더해, 어느 폴더의 명령 창에서나 kakao 만 입력해도 실행되게 합니다.
echo   관리자 권한은 필요 없고, 다른 PATH 항목은 바꾸지 않으며 원래 값은 따로 보관합니다.
echo   되돌리려면 되돌리기.bat 을 여세요. 아래에서 안내하는 낱말을 직접 입력해야 진행됩니다.
echo.
rem call "%~dp0kakao.cmd" 처럼 경로를 call 에 넘기면 폴더 이름의 ^ 와 % 가 한 번 더 해석되어 조용히 실패한다.
rem 그래서 이 폴더로 들어간 뒤 특수 글자가 없는 상대 경로(.\kakao.cmd)를 부른다.
rem PATH 를 직접 바꾸지 않는다. 바꾸는 일과 확인 질문은 모두 kakao path 가 한다(사람이 낱말을 직접 입력해야 진행된다).
pushd "%~dp0" 2>nul || goto :failed
if not exist ".\kakao.cmd" goto :failed_popd
call .\kakao.cmd path add --human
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
