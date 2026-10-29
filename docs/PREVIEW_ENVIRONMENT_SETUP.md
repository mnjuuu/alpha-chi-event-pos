# 임원진 시연용 Preview 환경 준비

이 절차는 기존 로컬 저장소와 DB를 보존하면서 실제 직원 정보가 없는 별도의
Supabase·Git·Vercel 환경을 만드는 방법이다. Production과 기존 Alpha-Chi 서비스에는
적용하지 않는다.

## 데이터와 저장소 경계

- `supabase/seed.sql`: 실제 행사 운영 Seed다. 실제 직원 이름과 코드 검증 자료가 있어
  **현재 저장소 밖으로 업로드하지 않는다**.
- `supabase/seed.preview.sql`: 테이블·메뉴·세트 구성·확정/미확정 설정만 포함한
  비식별 Preview Seed다. 직원, 관리자, 손님, 주문, 결제, 코인 데이터가 없다.
- `scripts/provision-preview-identities.mjs`: 실행 시점의 환경변수에서 가상 직원 코드와
  관리자 자격 증명을 받아 전용 Preview 프로젝트에만 등록한다. 코드 평문은 파일이나
  로그에 기록하지 않고 DB에는 SHA-256 조회값과 bcrypt cost 10 검증값만 저장한다.
- `scripts/create-preview-source.mjs`: 현재 Git 이력을 복제하지 않고 추적 파일만 새
  디렉터리로 복사한다. 운영 Seed를 제외하고 Preview Seed를 선택한 뒤 실제 직원
  fingerprint, 로컬 환경값, 토큰/JWT/DB URL 형태를 검사한다.

직원 로그인은 서버에서 공용 접근코드를 timing-safe 비교하고 개인 3자리 코드를
bcrypt로 검증한다. 성공 후에만 익명 Auth 사용자와 `staff_sessions` 행을 만들며,
RLS는 검증되지 않은 익명 사용자의 운영 데이터 접근을 차단한다. 공용코드,
개인코드, secret key는 브라우저 환경변수로 설정하지 않는다.

## 1. 민감한 이력이 없는 배포 소스 생성

원본 저장소가 clean인 상태에서 프로젝트 외부의 존재하지 않는 경로를 지정한다.

```bash
npm run preview:export -- \
  --output /absolute/path/alpha-chi-event-pos-preview-source \
  --init-git
```

결과 디렉터리는 원본 이력 없이 단일 root commit을 가진 별도 로컬 Git 저장소다.
`PREVIEW_SOURCE_MANIFEST.md`의 원본 커밋과 검사 결과를 확인한다.

다음 명령은 반드시 **새 Preview 소스 디렉터리에서** 실행해 확인한다.

```bash
git log --oneline --all
git remote -v
git status --short --branch
rg -n "insert into public.staff|code_lookup|code_hash" supabase/seed.preview.sql
```

마지막 검색은 결과가 없어야 한다. 원본 저장소에는 원격을 추가하거나 push하지 않는다.

## 2. 사용자가 생성해야 하는 전용 리소스

1. Supabase Dashboard에서 기존 프로젝트와 다른 `alpha-chi-event-pos-demo` 전용
   프로젝트를 만든다. 프로젝트 ref를 두 번 확인한다.
2. GitHub에서 비공개 빈 저장소를 만든다. 원본 저장소가 아니라 위에서 생성한
   sanitized 저장소에만 remote를 추가하고 단일 commit을 push한다.
3. Vercel에서 별도 `alpha-chi-event-pos` 프로젝트를 만들고 sanitized 비공개
   저장소만 연결한다. 기존 `alpha-chi` 프로젝트를 선택하지 않는다.
4. Supabase Dashboard에서 Anonymous sign-in과 이메일/비밀번호 로그인을 활성화하고
   TOTP 정책을 확인한다. 관리자 메일 발송이 필요하면 Preview 전용 SMTP를 설정한다.

이 단계들은 외부 리소스를 생성·연결하므로 사용자 승인과 대상 확인 전에는 자동으로
진행하지 않는다.

## 3. 마이그레이션과 비식별 Seed

아래 명령은 sanitized 저장소 안에서만 수행한다. 연결 직후 ref를 다시 확인하고 먼저
dry run을 검토한다.

```bash
npx supabase link --project-ref <DEMO_PROJECT_REF>
npx supabase db push --linked --dry-run
npx supabase db push --linked --include-seed
```

sanitized 저장소의 `supabase/config.toml`은 `seed.preview.sql`만 선택한다. 원격
`db reset`, 데이터 삭제, 운영 Seed 적용은 하지 않는다. 새 Supabase 프로젝트는
public 테이블 자동 Data API 노출이 꺼질 수 있으므로 마이그레이션의 명시적 GRANT와
RLS가 적용됐는지 pgTAP/Advisors로 다시 확인한다.

## 4. 가상 로그인과 관리자 등록

다음 값은 셸의 일시적 환경변수나 비밀 관리 도구에서만 제공한다. 명령 기록에 값을
직접 넣거나 `.env` 파일을 commit하지 않는다.

- `PREVIEW_SUPABASE_PROJECT_REF`
- `PREVIEW_SUPABASE_URL`
- `PREVIEW_SUPABASE_SECRET_KEY`
- `PREVIEW_WRITE_CONFIRMATION=alpha-chi-event-pos-preview:<DEMO_PROJECT_REF>`
- `DEMO_STAFF_1_CODE`, `DEMO_STAFF_2_CODE`, `DEMO_STAFF_3_CODE`: 서로 다른 임의의 3자리 값
- `DEMO_ADMIN_EMAIL`, `DEMO_ADMIN_PASSWORD`: 실제 운영 계정과 다른 시연 전용 값

입력과 대상만 검증하고 원격 쓰기를 하지 않는 명령:

```bash
npm run preview:provision -- --validate-only
```

대상 ref와 환경값을 사람이 확인한 뒤에만 실제 등록을 실행한다.

```bash
npm run preview:provision
```

스크립트는 URL hostname과 프로젝트 ref의 일치, 정확한 확인 문자열, 코드 형식과
중복을 검사한다. secret key나 로그인 코드를 출력하지 않는다. 관리자 MFA는 최초
시연 접근을 위해 선택 사항으로 등록되므로, MFA가 필요한 시연에서는 관리자 화면에서
TOTP를 등록한 뒤 `admin_profiles.mfa_required` 정책을 별도로 확정한다.

## 5. Vercel Preview 환경변수

Vercel 프로젝트와 팀을 확인한 후 다음 다섯 값만 **Preview 범위**에 설정한다.

- Config: `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`
- Secret: `SUPABASE_SECRET_KEY`, `STAFF_SHARED_ACCESS_CODE`,
  `LOGIN_RATE_LIMIT_PEPPER`

`SUPABASE_SECRET_KEY`에 `NEXT_PUBLIC_` 접두사를 붙이지 않는다. Production 범위에는
값을 추가하지 않는다. Preview URL은 Supabase Auth의 허용 URL에 추가한다.

프로젝트 연결 후에는 배포 직전에 반드시 다음 명령으로 정확한 프로젝트/팀을 확인한다.

```bash
vercel project inspect --non-interactive
```

확인 결과가 전용 프로젝트와 다르거나 `link_required`이면 배포하지 않는다.

## 6. Preview 배포 후 검증

- 직원 로그인 실패/성공, 5회 실패 후 해당 코드·소스 버킷만 잠금
- 미검증 익명 사용자의 테이블·주문·결제 접근 차단
- 테이블 조회, 회차 시작, 주문/추가/취소, 부분 제공, 코인, 결제
- 관리자 로그인, 현황, 정산, CSV와 일반 직원의 관리자 접근 차단
- 새로고침/재접속 후 데이터 영속성
- 실제 직원 이름·코드·기존 로컬 주문이 원격 DB에 없음을 확인

시연 데이터 초기화는 전용 프로젝트의 가상 UUID/표식 범위만 대상으로 하는 별도
검증된 절차가 마련되기 전까지 수행하지 않는다. Production 배포는 별도 승인 대상이다.
