import { redirect } from "next/navigation";
import { getCurrentAdminAuthState } from "@/lib/auth/current-admin";
import { isTestDataResetLocked } from "@/lib/admin/test-data-reset";
import { AdminLogoutButton } from "./logout-button";
import Link from "next/link";
import styles from "../admin.module.css";

export default async function ProtectedAdminLayout({ children }: { children: React.ReactNode }) {
  const state = await getCurrentAdminAuthState();

  if (state.status === "signed_out") redirect("/admin/login?reason=session_expired");
  if (state.status === "forbidden") redirect("/admin/login?reason=forbidden");
  if (state.status === "mfa_required") redirect("/admin/mfa");

  if (state.status === "unavailable") {
    return (
      <main className={styles.authMain}>
        <section className={styles.authCard}>
          <h1>관리자 인증 확인 실패</h1>
          <p className={styles.error}>보호된 관리자 기능을 표시하지 않았습니다.</p>
        </section>
      </main>
    );
  }

  // Hidden from the menu once the reset is locked for real operation.
  const showDataReset = !(await isTestDataResetLocked());

  return (
    <div className={styles.shell}>
      <header className={styles.header}>
        <div>
          <strong>ALPHA-CHI 관리자</strong>
          <p>{state.admin.email}</p>
        </div>
        <nav className={styles.adminNav} aria-label="관리자 메뉴">
          <Link href="/admin">운영 현황</Link>
          <Link href="/admin/settlement">정산 현황</Link>
          <Link href="/admin/finance">비용 · 설정</Link>
          <Link href="/admin/discounts">수동 할인</Link>
          <Link href="/admin/payments">결제 정정</Link>
          <Link href="/admin/exports">CSV</Link>
          {showDataReset ? <Link href="/admin/data-reset">데이터 초기화</Link> : null}
          <AdminLogoutButton />
        </nav>
      </header>
      <main className={styles.content}>{children}</main>
    </div>
  );
}
