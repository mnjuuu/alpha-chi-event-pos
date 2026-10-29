import { redirect } from "next/navigation";
import { getCurrentAdminAuthState } from "@/lib/auth/current-admin";
import { AdminMfaForm } from "./mfa-form";
import styles from "../admin.module.css";

export default async function AdminMfaPage() {
  const state = await getCurrentAdminAuthState();

  if (state.status === "signed_out") redirect("/admin/login?reason=session_expired");
  if (state.status === "forbidden") redirect("/admin/login?reason=forbidden");
  if (state.status === "authorized") redirect("/admin");

  if (state.status === "unavailable") {
    return (
      <main className={styles.authMain}>
        <section className={styles.authCard}>
          <h1>인증 상태 확인 실패</h1>
          <p className={styles.error}>잠시 후 다시 시도해 주세요.</p>
        </section>
      </main>
    );
  }

  return (
    <main className={styles.authMain}>
      <section className={styles.authCard}>
        <p className={styles.eyebrow}>ADMIN SECURITY</p>
        <h1>{state.needsEnrollment ? "MFA 등록" : "MFA 인증"}</h1>
        <p className={styles.muted}>
          {state.needsEnrollment
            ? "관리자 기능을 사용하려면 인증 앱에 TOTP를 등록해야 합니다."
            : "관리자 기능에 접근하려면 인증 앱의 코드를 입력하세요."}
        </p>
        <AdminMfaForm email={state.email} needsEnrollment={state.needsEnrollment} />
      </section>
    </main>
  );
}
