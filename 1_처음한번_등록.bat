@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "errorlevel="
set "kitExit=3"
chcp 65001 >nul
title 카카오톡 키트 - 전역 등록
echo.
echo   카카오톡 키트 (Kakao Kit) - 전역 등록
echo   이 파일은 kakao 를 어느 폴더에서나 치게 등록합니다. 처음 한 번 쓰세요.
echo.
echo   이 폴더를 내 계정의 PATH 에 한 줄 더해, 어느 폴더의 명령 창에서나 kakao 만 입력해도 실행되게 합니다.
echo   관리자 권한은 필요 없고, 다른 PATH 항목은 바꾸지 않으며 원래 값은 따로 보관합니다.
echo   다른 폴더로 이미 등록되어 있으면 그 한 줄을 이 폴더로 이어 줍니다. 등록을 옮기다 멈췄다면 새 폴더에서 이 파일을 다시 열어 마무리하세요.
echo   처음 한 번은 사용 동의가 먼저 필요합니다. 되돌리려면 3_등록취소.bat 을 여세요.
echo   등록할 때 바탕화면과 시작 메뉴에 이 키트의 2_메뉴열기.bat 바로가기도 만듭니다. 같은 이름이 이미 있으면 건너뛰고 덮어쓰지 않으며, 만들기 전에 안내에 따라 직접 확인해야 합니다.
echo   아래에서 안내하는 낱말과 동의 문장은 직접 입력해야 진행됩니다.
echo   입력 방법: 한/영 키로 한글 상태에서 입력하세요. 붙여넣기도 됩니다.
echo   'Terminate batch job (Y/N)?' 가 보이면 N 은 배치 종료를 거부하는 선택일 뿐입니다. 화면의 현재 단계와 결과를 확인한 뒤 그 안내를 따르세요.
echo.
rem call "%~dp0kakao.cmd" 처럼 경로를 call 에 넘기면 폴더 이름의 ^ 와 % 가 한 번 더 해석되어 조용히 실패한다.
rem 그래서 이 폴더로 들어간 뒤 특수 글자가 없는 상대 경로(.\kakao.cmd)를 부른다.
rem PATH 를 직접 바꾸지 않는다. 바꾸는 일과 확인 질문은 모두 kakao path 가 한다(사람이 낱말을 직접 입력해야 진행된다).
rem 사용 동의도 이 파일이 대신 입력하지 않는다: kakao consent --human 을 그대로 부르면 사람이 키보드로 직접 답한다(이미 동의했다면 묻지 않고 0 으로 끝난다).
rem 동의 답을 미리 넣거나(echo·파이프·리디렉션) --human 을 빼는 일은 하지 않는다.
echo   [1/3] 준비 확인: 이 폴더에서 실행할 수 있는지 파일이 있는지만 확인합니다. 설정은 건드리지 않습니다.
pushd "%~dp0" 2>nul || goto :failed
if not exist ".\kakao.cmd" goto :failed_popd
echo   확인 끝: 키트 실행 파일을 찾았습니다. 다음은 [2/3] 입니다.
echo.
echo   [2/3] 사용 동의: 동의가 없으면 등록과 전송이 막혀 있어 먼저 확인합니다. 처음 한 번만 직접 답하면 되고, 이미 동의하셨다면 묻지 않고 넘어갑니다.
echo.
call .\kakao.cmd consent --human
set "kitExit=%errorlevel%"
if not "%kitExit%"=="0" goto :declined
echo.
echo   확인 끝: 동의는 이 PC 에 저장되었습니다. 이후 등록을 취소하거나 마치지 못해도 동의는 남습니다. 다음은 [3/3] 입니다.
echo.
echo   [3/3] 전역 등록: 이 폴더를 내 계정의 PATH 에 한 줄 더하는 단계입니다. 아래 안내에 따라 직접 입력하세요.
echo.
call .\kakao.cmd path add --human
set "kitExit=%errorlevel%"
popd
if not "%kitExit%"=="0" goto :addIncomplete
echo.
echo   확인 끝: 위 안내가 등록 결과입니다(바로가기를 일부만 만들었다면 바로 위에 그렇게 적혀 있습니다). 다음 할 일: 이 키트 폴더의 2_메뉴열기.bat 을 여세요(바탕화면·시작 메뉴 바로가기로도 열 수 있습니다).
goto :done

:addIncomplete
echo.
echo   동의는 저장됐고 등록 단계가 완료되지 않았습니다. 바로 위 안내를 확인하세요.
goto :done

:declined
popd
echo.
echo   동의 단계가 끝나지 않아 설치를 마치지 않았어요. PATH 는 바꾸지 않았습니다.
echo   바로 위에 표시된 안내를 따르세요. 원인에 따라 안내가 다릅니다.
echo   동의를 취소했다면 동의는 사용 책임과 개인 정보 흐름에 대한 것이라 사람이 직접 확인합니다. 이 폴더에서 키보드로 직접 .\kakao.cmd consent --human 을 실행하거나 1_처음한번_등록.bat 을 다시 여세요.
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
