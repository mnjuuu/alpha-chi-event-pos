# ALPHA-CHI EVENT POS 인수인계

최종 갱신: 2026-10-30 (Asia/Seoul)

## 현재 기준점

- 배포에 사용할 비식별 저장소:
  `/Users/minju/Desktop/학교/알파카이/alpha-chi-event-pos-preview-source-8e2afaa`
- 브랜치: `main`
- 기능 기준 커밋: `22208aa` (`feat: finalize coin policy and item cancellations`)
- 직전 보안 커밋: `666cb4b` (`fix: restrict automatic RLS trigger RPC access`)
- 원본 저장소와 원본 Git 이력은 실제 직원 검증 자료를 포함하므로 원격 업로드 금지
- Git remote: 없음. 사용자가 별도 비공개 저장소를 확정하기 전 임의 생성·push 금지

## 전용 원격 Supabase 상태

- 프로젝트: `alpha-chi-event-pos-demo`
- Project Ref: `ihmrjedgnzwnwgclhnfx`
- 리전: 서울 `ap-northeast-2`
- 상태: `ACTIVE_HEALTHY`
- 적용됨: `20261028064852`부터 `20261029200000`까지 15개 마이그레이션
- 미적용: `20261029210000`, `20261029220000`
- 운영/Preview Seed, 직원, 관리자 계정: 아직 적용·생성하지 않음
- 기존 다른 Supabase 프로젝트에는 접근하거나 변경하지 않는다.

`npx supabase db push --linked --dry-run`의 현재 예정 목록은 정확히 다음 2개다.

1. `20261029210000_revoke_rls_auto_enable_api_execute.sql`
2. `20261029220000_final_coin_and_item_cancellation.sql`

두 파일 모두 로컬 검증은 완료됐지만 원격 적용은 별도 승인 전 금지한다. Seed는
dry-run 목록에 포함되지 않는다.

## 완료된 구현

- 단계 2~8: 직원 인증, 테이블, 주문·제공, 혜택·코인·결제, 미팅,
  관리자 MFA·현황·정산·비용·할인·결제 정정·CSV, 로컬 통합 검증
- A/F 세트 옵션을 주문 스냅샷에 저장하고 제공 화면에 표시
- 세트 A~F는 유료 주문 후 구성품 전체 제공 완료 시 세트당 코인 3개 적립
- 세트는 코인 교환 메뉴가 아니며 기존 원장·과거 주문 스냅샷은 소급 변경하지 않음
- 메뉴별·복수·전체 선택, 부분 수량 취소, 6개 고정 사유와 OTHER 상세 사유
- 취소 직원·시각·항목·수량·사유의 append-only 감사 이력
- 제공/코인/혜택 이력, 결제 대기·완료 상태의 직원 취소 차단
- 취소 RPC는 회차 잠금, 항목 잠금, 트랜잭션, 멱등키로 부분 적용과 중복 처리 방지
- 기존 자유 입력 주문 전체 취소 HTTP 경로는 `410 Gone`으로 종료
- 일반 메뉴 주문이 `options: null` 때문에 거부되던 실제 브라우저 회귀를 수정
- hosted Supabase의 `ensure_rls` 이벤트 트리거를 유지하면서
  `rls_auto_enable()`의 PUBLIC/anon/authenticated 직접 실행 권한만 조건부 회수

## 최근 검증 결과

- Vitest: 16 files, 60 tests 통과
- 격리된 빈 Supabase 재구성: 17개 마이그레이션 + `seed.preview.sql` 적용 성공
- pgTAP 전체: 18 files, 385 assertions 통과
- TypeScript: `npm run typecheck` 통과
- Production build: `npm run build` 통과, 37개 App Router 페이지 생성
- Schema replay: `npx supabase db diff --local` → schema drift 없음
- DB lint: `public,private` 오류 없음
- DB advisors: 경고 없음
- 실제 Chromium(격리 로컬 DB): 직원 로그인 → A01 회차 시작 → 일반 메뉴 2개 주문
  → 1개 부분 취소 → 23,800원에서 11,900원으로 갱신 → 예상 코인 2개에서 1개로
  갱신 → 취소 감사 이력 표시 확인
- 새 취소 UI: 320/390/430px에서 수평 오버플로 없음
- 물리 휴대전화와 행사장 Wi-Fi/LTE: 미검증

브라우저 캡처는 Git 제외 경로 `output/playwright/final-event/`에 있다. 테스트에는
격리 프로젝트의 `[TEST]` 직원과 임시 주문만 사용했으며 서울 원격에는 기록하지 않았다.

## 데이터·보안 경계

- 이 저장소에는 `supabase/seed.sql`이 없고 `supabase/seed.preview.sql`만 있다.
- Preview Seed는 21개 테이블, 33개 메뉴, 세트 구성·설정만 포함하며 직원·관리자·주문·결제는 없다.
- 실제 직원 27명은 Git 밖의 서버 측 프로비저닝 절차로 등록한다. 전체 학번이나 개인코드
  평문을 원격 DB, Git, 문서, 로그에 저장하지 않는다.
- 직원 로그인은 서버에서 공용 접근코드를 timing-safe 비교하고 개인 3자리 코드를
  SHA-256 조회값 + bcrypt 검증값으로 검사한 뒤 익명 Auth 세션을 만든다.
- 서비스 키는 서버 전용이며 `NEXT_PUBLIC_` 환경변수로 설정하지 않는다.
- 중요 변경 RPC는 `service_role`만 실행하고 HTTP API가 직원/관리자 권한을 먼저 검증한다.
- 미검증 익명 사용자, 일반 직원, 프로필 없는/비활성 관리자, MFA 미완료 관리자는
  권한 밖 데이터와 관리자 기능에 접근할 수 없다.

## 확정 운영 정책

- 직원 세션 최대 8시간, 개인코드·요청 출처 버킷별 5회 실패 시 15분 잠금
- 결제는 계좌이체 후 실제 입금 확인, 일반 유료 매출 업주 몫은 할인 전 50%
- 회원 10% 할인은 동아리 전액 부담, 주류 2병 혜택과 중복 불가
- 실물 코인은 실제 회수 전 회수 완료로 기록 금지
- 일반 안주와 유료 소주·맥주는 제공 완료 수량당 1코인, 음료 0코인
- 세트 A~F는 모든 구성품 제공 완료 수량당 3코인
- 회원 무료 주류, 코인 무료 메뉴, 미팅 메뉴는 코인 재적립 없음
- 제공·결제 이력이 있는 취소/정정은 관리자 감사 절차가 필요하며 원장을 삭제하지 않음

## 임의 확정 금지 정책

- 미팅 선입금·기본 제공 메뉴·추가 주문의 최종 업주 정산 방식
- 코인 무료 제공 메뉴의 최종 업주 정산 방식
- 수동 할인 및 비용의 최종 정산 반영 방식
- 후속 회차가 생긴 뒤 결제 취소 처리 방식
- 자동 백업/PITR의 실제 활성화 여부와 복구 시점 목표

이 항목은 `UNCONFIRMED`/`PROVISIONAL`로 분리하며 최종 지급액에 합산하지 않는다.

## 다음 정확한 작업

1. 사용자의 원격 변경 승인을 받은 뒤 대상 ref/name/region을 다시 확인한다.
2. dry-run 목록이 위 2개와 동일한지 재확인하고 `db push --linked`로 마이그레이션만 적용한다.
3. 원격 migration list, RLS, RPC 권한, Advisors, Data API 차단을 읽기 전용으로 재검증한다.
4. Auth 정책(anonymous, email/password, 최소 12자, 공개 가입 제한)을 별도 승인 하에 적용한다.
5. 비식별 운영 Seed를 원격에 적용하되 기존 행 삭제·reset은 하지 않는다.
6. 실제 직원 27명과 관리자/MFA를 Git 밖에서 등록하고 성공·차단 흐름을 검증한다.
7. 별도 비공개 GitHub/Vercel Preview를 구성하고 배포 URL 전체 E2E 및 실제 휴대전화 검증을 수행한다.
8. 결과 보고와 명시적 승인 전 Production 승격 금지.

상세 순서와 중단 조건은 `docs/FINAL_EVENT_READINESS.md`를 따른다.
