# 세트메뉴 코인 가격 및 선택 옵션 검증 결과

검증일: 2026-10-29  
기준 환경: 로컬 Supabase `127.0.0.1:54321`, Next.js 로컬 개발 서버

## 구현 범위

- SET-A부터 SET-F까지 코인 교환 가격을 3코인으로 통일
- A세트 치킨 맛 `기본`, `간장`, `양념` 필수 선택
- F세트 유형 `샤베트류`, `빙수류`와 실제 메뉴 기반 세부 선택 필수화
- 선택값을 `order_items.option_snapshot`에 주문 시점 스냅샷으로 보존
- 신규·추가 주문, 코인 교환, 주문 이력, 제공 화면에 같은 검증과 표시 적용
- 선택한 F세트 디저트를 제공 대상 구성품으로 사용
- 기존 주문 스냅샷과 다른 메뉴의 가격·코인 정책은 소급 변경하지 않음

빙수 선택지는 Seed에 이미 존재하는 `양푼망고빙수`, `양푼블루베리빙수`를
사용한다. 샤베트 화면명 `A샤베트`, `B샤베트`는 각각 기존 메뉴
`수박샤베트`, `파인애플샤베트`에 대응하며 두 이름을 스냅샷에 함께 보존한다.

## DB 변경

- 마이그레이션: `supabase/migrations/20261029200000_set_menu_options.sql`
- `order_items.option_snapshot jsonb not null default '{}'`
- 서버 전용 `private.normalize_set_options`에서 옵션 누락·변조·잘못된 조합 차단
- `place_order`, `redeem_coins_with_options`, 제공 RPC에서 옵션을 재검증
- 기존 `redeem_coins`는 호환 래퍼로 유지하되 A/F 옵션 누락 요청은 차단
- 신규 RPC는 `service_role`만 실행 가능하며 `anon`, `authenticated`에는 직접 권한 없음

## 자동 검증

- `npm run typecheck`: 통과
- `npm test`: 16개 파일, 58개 테스트 통과
- `npm run test:db`: 16개 파일, 352개 pgTAP 통과
- `npm run test:set-concurrency`: 동일 멱등키 10회에서 원장 1건, 서로 다른 요청
  8회에서 각 -3코인 원장 8건 확인
- `npm run build`: Next.js 프로덕션 빌드 통과
- 앱 스키마 DB lint: 오류 없음
- DB advisors: 문제 없음

SQL 테스트는 6개 세트의 3코인 정책, 기존 비세트 정책 불변, A/F 모든 정상
선택값, 누락·잘못된 조합 차단, 선택 디저트 제공, 과거 스냅샷 불변,
잔액 부족 및 중복 요청 무결성을 포함한다.

## 브라우저 검증

Chrome 자동화에서 390×844를 기본으로 직원 로그인부터 신규 주문, 추가 주문,
제공, 코인 교환, 결제 대기까지 확인했다. F세트 유형 변경 시 이전 세부 선택이
초기화되며, 주문 이력과 제공 화면에 실제 선택값이 유지되는 것을 확인했다.

- 320px, 390px, 430px: 주요 확인 화면의 문서 수평 오버플로 없음
- 주요 선택·수량·확정 버튼: 44 CSS px 이상 터치 영역 적용
- 관리자 운영 현황·정산 화면과 미팅 화면도 390px에서 수평 오버플로 없음
- 1440×900 데스크톱 주문·관리자 화면 확인
- 브라우저 콘솔 오류 없음

캡처는 Git에 포함하지 않는 `output/playwright/set-menu-mobile`과
`output/playwright/set-menu-desktop`에 있다. 실제 물리 휴대전화의 터치,
키보드, 행사장 네트워크 검증은 수행하지 않았다.

## 시연 환경 상태

브라우저 검증 후 `npm run demo:reset`과 `npm run demo:verify`를 실행해 고정된
시연 초기 상태로 복원했다. 브라우저에서 새로 만든 시연 테이블 회차도 정리되도록
시연 테이블 ID에서 회차를 역조회하는 방식으로 cleanup을 보완했다. prepare/reset은
자격정보를 로그에 출력하지 않으며 필요할 때만 `npm run demo:credentials`로 확인한다.

원격 Supabase, 운영 데이터, 배포 환경은 조회하거나 변경하지 않았다.
