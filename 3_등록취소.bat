@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "errorlevel="
set "kitExit=3"
chcp 65001 >nul
title 카카오톡 키트 - 전역 등록 해제
echo.
echo   카카오톡 키트 (Kakao Kit) - 전역 등록 해제
echo   이 파일은 등록한 PATH 한 줄만 뺍니다. 등록을 풀고 싶을 때 쓰세요.
echo.
echo   1_처음한번_등록.bat 이 더한 PATH 한 줄만 뺍니다. 다른 PATH 항목과 보관한 대화는 건드리지 않습니다.
echo   이 키트가 만든 바탕화면·시작 메뉴 바로가기도 함께 지웁니다. 직접 고치셨거나 옮기신 바로가기는 그대로 둡니다.
echo   등록을 옮기다 멈춘 표식이 남아 있으면 이 파일은 표식만 지웁니다. 그것은 등록 해제가 아니니, 해제하려면 한 번 더 여세요.
echo   아직 사용 동의를 하지 않았다면 동의 확인이 먼저 나오고, 동의하시면 동의 기록이 먼저 저장될 수 있습니다.
echo   아래에서 안내하는 낱말과 동의 문장은 직접 입력해야 진행됩니다.
echo   입력 방법: 한/영 키로 한글 상태에서 입력하세요. 붙여넣기도 됩니다.
echo   'Terminate batch job (Y/N)?' 가 보이면 N 은 배치 종료를 거부하는 선택일 뿐입니다. 화면의 현재 단계와 결과를 확인한 뒤 그 안내를 따르세요.
echo.
rem call "%~dp0kakao.cmd" 처럼 경로를 call 에 넘기면 폴더 이름의 ^ 와 % 가 한 번 더 해석되어 조용히 실패한다.
rem 그래서 이 폴더로 들어간 뒤 특수 글자가 없는 상대 경로(.\kakao.cmd)를 부른다.
rem PATH 를 직접 바꾸지 않는다. 바꾸는 일과 확인 질문은 모두 kakao path 가 한다(사람이 낱말을 직접 입력해야 진행된다).
rem 사용 동의도 이 파일이 대신 입력하지 않는다: kakao consent --human 을 그대로 부르면 사람이 키보드로 직접 답한다(이미 동의했다면 묻지 않고 0 으로 끝난다).
rem 동의 답을 미리 넣거나(echo·파이프·리디렉션) --human 을 빼는 일은 하지 않는다.
pushd "%~dp0" 2>nul || goto :failed
if not exist ".\kakao.cmd" goto :failed_popd
echo   먼저 사용 동의를 확인합니다. 처음 한 번만 직접 답하면 되고, 이미 동의하셨다면 묻지 않고 넘어갑니다. 지금 동의하시면 동의 기록이 먼저 저장될 수 있습니다.
echo.
call .\kakao.cmd consent --human
set "kitExit=%errorlevel%"
if not "%kitExit%"=="0" goto :declined
echo.
call .\kakao.cmd path remove --human
set "kitExit=%errorlevel%"
popd
goto :done

:declined
popd
echo.
echo   동의 단계가 끝나지 않아 되돌리기를 마치지 않았어요. PATH 는 바꾸지 않았습니다.
echo   바로 위에 표시된 안내를 따르세요. 원인에 따라 안내가 다릅니다.
echo   동의를 취소했다면 동의는 사용 책임과 개인 정보 흐름에 대한 것이라 사람이 직접 확인합니다. 이 폴더에서 키보드로 직접 .\kakao.cmd consent --human 을 실행하거나 3_등록취소.bat 을 다시 여세요.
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
