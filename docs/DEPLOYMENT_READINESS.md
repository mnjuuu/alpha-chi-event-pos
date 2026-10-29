# 배포·운영 준비 체크리스트

감사일: 2026-10-29. 이 문서는 준비 상태를 기록하며 실제 배포, 원격 DB 변경,
백업 생성·복원을 실행하지 않는다.

## 코드 기준 확인 완료

- production build와 동적/정적 라우트 생성 통과
- `src/proxy.ts`가 공개 URL·게시 가능 키만 사용해 Auth 쿠키를 갱신
- 서버 비밀 키, 직원 공용 코드, 로그인 제한 pepper는 `NEXT_PUBLIC_` 접두사가 없음
- `.env*`, `.vercel`, Supabase 로컬 상태, `.next`가 Git에서 제외됨
- `.env.example`에 필요한 5개 변수의 placeholder만 존재
- 소스와 브라우저/라우트 빌드 산출물에 로컬 비밀 값이 없음을 검색으로 확인
- 모든 현재 public 테이블 RLS와 관리자/직원 권한은 pgTAP 회귀 검증 대상
- 앱 스키마 DB lint와 advisors 경고 없음
- 현재 `.env.local`의 Supabase URL은 `127.0.0.1:54321`이며 로컬 전용
- Supabase CLI의 `linked_project`는 `null`, `.vercel/project.json`도 없음

## 실제 운영 환경에서 필수 확인 — 미검증

1. 새 행사 전용 Supabase 프로젝트 ref와 Vercel 프로젝트 ID를 두 사람이 확인한다.
2. 서울과 가장 가까운 리전/컴퓨트/연결 제한을 선택하고 20명 부하를 원격에서 재측정한다.
3. 마이그레이션을 먼저 적용하고 Seed 대상·27명 명단·메뉴·테이블을 읽기로 대조한다.
4. Anonymous Sign-ins, 이메일 로그인, TOTP MFA를 운영 정책대로 설정한다.
5. 실제 관리자 계정을 콘솔에서 생성하고 활성 `admin_profiles`와 MFA AAL2를 확인한다.
6. Auth 이메일/SMTP, 발신 도메인, 비밀번호 재설정 경로를 확인한다.
7. Vercel Production 환경에 5개 변수를 값 범위에 맞게 넣고 Secret 값이 Preview나
   브라우저에 노출되지 않는지 확인한다.
8. HTTPS 도메인, 행사장 Wi-Fi/LTE, 최신 iOS Safari/Android Chrome에서 시연한다.
9. Supabase Dashboard에서 백업 보존 기간/PITR 가능 여부와 복원 담당자를 확인한다.
10. Vercel·Supabase 오류 로그, 알림 수신자, 장애 연락망과 수기 전환표를 확인한다.
11. 배포된 응답의 CSP/HSTS/보안 헤더 정책을 결정한다. 현재 `next.config.ts`에는
    별도 보안 헤더가 없어 운영 전 정책 확정이 필요하다.
12. 행사 종료 후 CSV 보존, 개인정보 삭제, 프로젝트 종료 시점을 확정한다.

## 현재 결론

로컬 코드와 DB 회귀 기준은 통과했지만 실제 운영 프로젝트, 백업/PITR, SMTP,
도메인/HTTPS, 물리 기기, 행사장 네트워크, 모니터링이 확인되지 않았다. 따라서 현재
상태는 **로컬 시연 가능 / 운영 배포 승인 전**이며, 운영 준비 완료로 표시하지 않는다.

