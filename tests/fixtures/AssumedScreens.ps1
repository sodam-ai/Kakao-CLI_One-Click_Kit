# 가정: 로그인 화면과 잠금 화면의 컨테이너 창 이름. 실제 카카오톡에서 읽어 확인한 값이 아니다(2026-11-15 에 확인한 것은 채팅·검색·친구 탭뿐이다).
# 제품 코드는 이 값을 쓰지 않는다: 메인 창 루트 이름(OnlineMainView_)이 안 보이면 'unknown' 이라 아무것도 입력하지 않는다.
# 실제 화면을 읽어 확인하면 여기만 고친다. 쓰는 곳: Sim.Tests.ps1(가짜 화면), InputProbe.Tests.ps1(판정 확인).
$script:AssumedScreenNames = @{
    loggedOut = @('EVA_ChildWindow')
    locked    = @('LockModeView_1')
}
