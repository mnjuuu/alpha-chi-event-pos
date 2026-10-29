# 운영 데이터·인증·Preview 배포 준비

현재 서울 프로젝트 `ihmrjedgnzwnwgclhnfx`에는 17개 마이그레이션만 적용되어 있고
테이블·메뉴·직원·관리자·주문 데이터는 0행이다. 이 문서는 다음 쓰기 작업의 입력과
안전장치를 고정하며, 별도 승인 전에는 명령을 실행하지 않는다.

## 1. Auth 설정안

`supabase/config.toml`은 다음 정책을 표현한다.

- 일반 Auth 가입 기능은 켜 두어 직원의 anonymous user 생성 허용
- `auth.enable_anonymous_sign_ins = true`
- 공개 이메일 가입만 `auth.email.enable_signup = false`로 차단
- 관리자 비밀번호 최소 12자
- TOTP 등록·검증 활성화, 전화 MFA 비활성화
- 이메일 관리자 계정은 브라우저 회원가입이 아니라 서버 Admin API로만 생성

Preview URL 확정 전에는 `site_url`과 redirect URL을 원격에 push하지 않는다. URL 확정
후 Preview 도메인만 허용하고, 기존 다른 서비스 URL을 재사용하지 않는다.

## 2. 비식별 기본 데이터

`supabase/seed.preview.sql`은 다음만 포함한다.

- 물리 테이블 21개
- 메뉴 33개와 A~F 세트 구성
- 세트 코인 3개 적립, 확정/미확정 운영 설정

직원, 관리자, 손님, 주문, 결제, 혜택, 코인 원장은 포함하지 않는다. `ON CONFLICT`
upsert이므로 반복 실행할 수 있지만, 실행 직전 대상 ref와 현재 0행 상태를 다시 확인한다.
`db reset`이나 데이터 삭제는 사용하지 않는다.

## 3. 실제 직원 27명 등록

실제 명단과 코드 검증값은 Git 밖의 owner-only JSON 파일로 준비한다. 파일 권한은
`chmod 600`이어야 하며 저장소 안 경로는 스크립트가 거부한다.

```json
[
  {
    "id": "<stable UUID>",
    "displayName": "<직원 표시명>",
    "codeLookup": "<3자리 코드의 SHA-256 hex>",
    "codeHash": "<bcrypt cost 10 verifier>"
  }
]
```

정확히 27행이어야 하고 id·표시명·lookup은 각각 고유해야 한다. 학번 전체와 코드 평문은
이 파일이나 원격 DB에 넣지 않는다. 검증만 수행하는 명령은 다음과 같다.

```bash
npm run operating:staff:provision -- --validate-only
```

실제 실행은 프로젝트 ref/URL/확인문자와 서버 secret key가 모두 일치해야 하며, 기존
미등록 직원을 삭제하지 않는다. Secret과 verifier는 출력하지 않는다.

## 4. 외부 배포 리소스 상태

- GitHub CLI: `mnjuuu` 계정으로 인증됨
- Git remote: 없음
- Vercel CLI: 설치됐지만 현재 인증 토큰이 유효하지 않음
- `.vercel` 프로젝트 연결: 없음

사용자가 전용 비공개 GitHub 저장소 이름을 확정한 뒤에만 이 sanitized 저장소에 remote를
추가한다. 원본 저장소는 절대 push하지 않는다. Vercel은 `vercel login`을 완료한 뒤 별도
프로젝트를 생성·연결하고 Preview 환경변수만 설정한다. Production 배포는 별도 승인 대상이다.

## 5. 다음 승인 단위

1. 원격 Auth 정책 적용과 비식별 Seed 적용
2. Git 밖 직원 verifier 파일 검증 후 실제 직원 27명 upsert
3. 관리자 계정 생성, 활성 profile 연결, MFA 등록·AAL2 검증
4. 전용 비공개 GitHub 저장소 연결과 sanitized 이력 push
5. 별도 Vercel Preview 프로젝트 연결·환경변수·전체 E2E

각 단위에서 대상 ref, 변경 범위, 전후 행 수와 실패 시 중단 조건을 다시 확인한다.
