# Preview 배포 준비 감사

감사일: 2026-10-29  
감사 기준 커밋: `694a3d751e48b2644501ae74c0fa12b159ae2cd4`

이 문서는 임원진 시연용 Vercel Preview 배포 가능 여부를 판정한다. 이번 감사에서는
Vercel/Supabase 프로젝트 생성·연결, 원격 마이그레이션·Seed, 환경변수 변경,
배포를 실행하지 않았다.

## 결론

**8단계의 로컬 검증 범위는 완료됐지만 Preview 배포는 차단 상태다.** 다음 세 조건이
모두 충족되지 않았다.

1. 이 저장소에는 Git 원격과 `.vercel/project.json`이 없고, 계정에도
   `alpha-chi-event-pos` 전용 Vercel 프로젝트가 없다.
2. Supabase 계정에는 이 POS 전용 Preview 프로젝트가 없다. 확인된 프로젝트는 다른
   서비스용이므로 연결하거나 변경하면 안 된다.
3. `supabase/seed.sql`은 확정된 실제 직원 명단과 3자리 코드의 검증 자료를 포함한다.
   3자리 값은 탐색 공간이 작아 해시만으로도 시연용 공개 환경에 안전하지 않다.
   이 Seed를 Preview DB나 원격 Git/Vercel 소스에 그대로 올릴 수 없다.

따라서 전용 시연 DB와 비식별 시연 Seed가 준비되기 전에는 Preview URL을 만들거나
기존 `alpha-chi`, 출석, 사물함, 면접 등 이름이 비슷한 프로젝트에 연결하지 않는다.

## 8단계 실제 상태

| 계획 항목 | 판정 | 실제 증적 | 남은 범위 |
|---|---|---|---|
| P8-1 기준선·환경 고정 | 완료 | `353406a`, 원격 미연결 상태 기록 | 없음 |
| P8-2 동시성·멱등성 | 완료(로컬) | `826c690`, 동시 8개 시나리오 통과 | 원격 환경 재측정 |
| P8-3 부하·응답시간 | 완료(로컬) | `24282aa`, 10/20명 100%; 읽기 p95 86~498ms, 로그인 p95 1.29/2.71초 | Vercel/원격 DB/행사장 SLA |
| P8-4 장애·복구 | 완료(로컬 서비스) | `148c996`, DB 중단 503·복구 후 401, 재시도 멱등성 | 원격 백업/PITR 실제 복원 |
| P8-5 브라우저 통합 | 완료(Chromium) | `9d44b67`, 직원·관리자 흐름과 390×844 검증, fixture 정리 | 물리 휴대전화·Safari·행사장 네트워크 |
| P8-6 배포 준비 | 완료(감사) | `41d999f`, 로컬 환경 계약·빌드·DB lint/advisors | 전용 원격 프로젝트·Auth/SMTP·HTTPS·모니터링 |
| P8-7 전체 회귀 | 완료 | `02f3733`, 당시 Vitest 57·pgTAP 324·typecheck·build 통과 | 배포 URL 회귀 |
| 후속 세트/모바일 변경 회귀 | 완료(로컬) | `d7c4e5f`, `694a3d7`; Vitest 58·pgTAP 352·typecheck·build 통과 | 물리 기기·배포 URL |

DB 중단 후 애플리케이션 복귀는 검증했지만 실제 백업 파일을 원격 프로젝트에
복원하거나 PITR을 실행한 것은 아니다. 브라우저 검증은 실제 Chromium 자동화와
320/390/430px 에뮬레이션이며 실제 휴대전화 검증으로 보고하지 않는다.

## 배포 전 안전성 감사

- 브랜치/기준: `main`, 기준 HEAD `694a3d7`; 감사 시작 시 작업 트리 clean.
- Git 원격: 없음. 새 저장소를 임의로 만들지 않았다.
- Vercel: CLI `project inspect --non-interactive`가 `link_required`를 반환했다.
  계정 검색에서도 정확한 이름의 전용 프로젝트가 없었다.
- Supabase: `supabase/.temp/project-ref`가 없고, 계정에는 POS 전용 프로젝트가 없다.
- 로컬 환경: `.env.local`의 DB 호스트는 `127.0.0.1:54321`; 로컬 전용이다.
- 환경변수 계약: `NEXT_PUBLIC_SUPABASE_URL`,
  `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SECRET_KEY`,
  `STAFF_SHARED_ACCESS_CODE`, `LOGIN_RATE_LIMIT_PEPPER` 다섯 개다.
- Git 추적 환경 파일은 placeholder만 있는 `.env.example`뿐이다. `.env.local`,
  `.env.demo.local`, `.demo-backups`, `.vercel`, Supabase 임시 상태는 제외된다.
- 현재 파일과 Git 기록의 토큰/JWT/DB URL 패턴 검색에서 실제 비밀값은 발견하지
  못했다. 키 이름과 문서의 예시 문자열만 확인됐다.
- 단, `supabase/seed.sql`의 실제 직원 이름과 코드 검증 자료는 비밀키는 아니어도
  개인정보·인증자료다. 원격 시연 소스로 취급하지 않는다.
- 로컬 시연 스크립트는 localhost:54321, 프로젝트 ID, 원격 link 부재를 검사하고
  고정 DEMO UUID만 초기화한다. 이 안전장치 때문에 원격 시연 DB에는 사용할 수 없다.
- 로컬 시연 전 전체 DB dump 한 개와 기준 표식이 존재한다. 내용은 Git 제외이며
  감사 중 파일 권한을 소유자 전용(`0600`)으로 강화했다.

## 전용 Preview 환경을 만들 때 필요한 사용자 작업

아래 작업은 기존 서비스와 분리된 새 리소스임을 사람이 확인한 뒤에만 진행한다.

1. Supabase Dashboard에서 `alpha-chi-event-pos-demo` 같은 전용 시연 프로젝트를
   새로 만들고, 기존 출석·사물함·포털·면접 프로젝트가 아님을 확인한다.
2. 실제 직원 명단/코드를 제외한 별도의 비식별 demo Seed를 준비한다. 기존
   `supabase/seed.sql`을 복사 적용하지 않는다. 관리자와 직원 자격 증명은 프로젝트
   외부의 비밀 관리 수단으로 생성한다.
3. 전용 프로젝트에 마이그레이션만 순서대로 적용한 뒤 RLS/권한 테스트를 실행한다.
   원격 reset이나 기존 데이터 삭제 명령은 사용하지 않는다.
4. Anonymous sign-in, 이메일 로그인, TOTP 정책을 확인하고 시연 관리자 프로필은
   전용 Auth 사용자에만 연결한다.
5. Git 저장소를 새로 만들거나 연결해야 한다면 사용자가 대상과 접근 범위를 직접
   확정한다. 기존 `alpha-chi` Vercel 프로젝트를 재사용하지 않는다.
6. 전용 `alpha-chi-event-pos` Vercel 프로젝트를 만든 뒤 프로젝트 ID/팀을 확인하고
   이 디렉터리를 명시적으로 연결한다.
7. 위 다섯 환경변수를 **Preview 범위에만** 저장한다. 공개 URL/게시 가능 키 외의
   세 값은 서버 비밀로 유지하며 Production에는 넣지 않는다.
8. Preview URL을 Supabase Auth 허용 URL에 추가한 뒤 Preview 배포를 실행한다.
9. 로그인→테이블→회차→주문/추가/취소/부분 제공→코인→결제→관리자 현황/정산을
   검증하고, 새로고침/재접속 영속성과 RLS 차단을 확인한다.
10. 초기화는 전용 시연 식별자만 삭제·재생성하는 별도 원격 demo 절차가 준비된 뒤
    수행한다. 로컬 `demo:reset`을 원격 대상으로 우회하지 않는다.

## 이번 감사에서 실행하지 않은 작업

- Vercel Preview/Production 배포 및 URL 생성
- 기존 Vercel 프로젝트 연결 또는 환경변수 변경
- Supabase 프로젝트 생성·link·migration·Seed·reset
- 원격 로그인/주문/결제/관리자 E2E와 영속성 검증
- 실제 휴대전화, Safari/Android Chrome, 행사장 Wi-Fi/LTE 검증
- 원격 백업/PITR/복원 검증

위 미검증 항목은 전용 시연 환경이 준비된 뒤 별도 체크포인트에서 수행한다.
