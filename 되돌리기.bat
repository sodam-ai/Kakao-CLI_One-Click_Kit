@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "errorlevel="
set "kitExit=3"
chcp 65001 >nul
title 카카오톡 키트 - 전역 등록 해제
echo.
echo   카카오톡 키트 (Kakao Kit) - 전역 등록 해제
echo.
echo   설치.bat 이 더한 PATH 한 줄만 뺍니다. 다른 항목과 설정, 보관한 대화는 그대로입니다.
echo   아래에서 안내하는 낱말을 직접 입력해야 진행됩니다.
echo.
rem call "%~dp0kakao.cmd" 처럼 경로를 call 에 넘기면 폴더 이름의 ^ 와 % 가 한 번 더 해석되어 조용히 실패한다.
rem 그래서 이 폴더로 들어간 뒤 특수 글자가 없는 상대 경로(.\kakao.cmd)를 부른다.
rem PATH 를 직접 바꾸지 않는다. 바꾸는 일과 확인 질문은 모두 kakao path 가 한다(사람이 낱말을 직접 입력해야 진행된다).
pushd "%~dp0" 2>nul || goto :failed
if not exist ".\kakao.cmd" goto :failed_popd
call .\kakao.cmd path remove --human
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
