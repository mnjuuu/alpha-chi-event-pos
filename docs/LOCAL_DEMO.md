# 임원진 로컬 시연 환경

## 안전 범위

- 대상은 `supabase/config.toml`의 `alpha-chi-event-pos` 로컬 프로젝트와 `http://127.0.0.1:54321`뿐이다.
- 원격 프로젝트 링크가 있거나 API 주소가 로컬이 아니면 스크립트가 중단된다.
- 전체 DB reset은 사용하지 않는다. 시연 데이터는 고정 UUID와 `[DEMO]` 표식으로 구분하며, 초기화 시 그 범위만 삭제·재생성한다.
- 최초 준비 전에 `.demo-backups/`에 로컬 DB 전체 custom dump를 한 번 생성하고 `pg_restore --list`로 읽을 수 있는지 확인한다. 이 폴더와 `.env.demo.local`은 Git에서 제외된다.
- 백업은 비상 복구용이다. 전체 복원은 기존 로컬 데이터를 덮을 수 있으므로 자동화하지 않았으며, 대상 검토 후 수동으로만 수행한다.

## 준비와 실행

필수 조건은 Docker Desktop, Node.js/npm, 로컬 Supabase CLI다.

```bash
npm install
npm run db:start
npm run demo:prepare
npm run demo:verify
npm run demo:credentials
npm run demo:start
```

- 직원 로그인: `http://localhost:3000/login`
- 관리자 로그인: `http://localhost:3000/admin/login`
- 시연 전용 로그인 값은 `npm run demo:credentials`로 현재 맥에서만 확인한다. 실제 행사 코드나 운영 계정을 사용하지 않는다.
- 관리자는 시연 편의를 위해 로컬에서만 MFA 미필수로 생성된다.

시연 데이터는 빈 테이블 1개, 진행 중 주문·부분 제공·코인 지급 테이블 1개, 회원 10% 할인·계좌이체 결제 완료 테이블 1개로 구성된다. 메뉴는 반복 가능한 기존 로컬 Seed를 참조하며 별도 복제하지 않는다.

## 권장 시연 순서

1. 직원 로그인 후 `[DEMO] 임원진 시연 빈 테이블`의 이용 회차를 시작한다.
2. 메뉴 주문과 추가 주문을 입력한다.
3. 제공 화면에서 일부 또는 전체 제공을 처리한다.
4. 코인 지급·교환 원장을 확인한다.
5. 결제 시작, 입금 확인, 결제 완료를 진행한다.
6. 관리자 로그인 후 운영 현황, 정산, CSV를 확인한다.

## 최초 상태 복원과 종료

```bash
# 앱이 실행 중이면 Ctrl-C로 종료
npm run demo:reset
npm run demo:verify

# 모든 시연 데이터만 제거하려는 경우
npm run demo:cleanup

# 로컬 Supabase 종료
npm run db:stop
```

`demo:reset`은 기존 비밀값을 유지하면서 시연 전용 행만 다시 만든다. 실제 운영 데이터나 표식이 다른 로컬 데이터를 삭제하지 않는다.

## 백업 복구 주의

`.demo-backups/BASELINE`이 가리키는 dump는 준비 직전의 전체 로컬 DB다. 전체 복원은 파괴적일 수 있으므로 자동 명령으로 제공하지 않는다. 복구가 필요하면 먼저 현재 DB를 추가 백업하고, `supabase_db_alpha-chi-event-pos` 컨테이너와 dump 파일명을 직접 확인한 뒤 수행한다. 원격 DB에는 이 파일을 복원하지 않는다.
