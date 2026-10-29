import { redirect } from "next/navigation";
import { getCurrentAdminAuthState } from "@/lib/auth/current-admin";
import { AdminLoginForm } from "./login-form";
import styles from "../admin.module.css";

type AdminLoginPageProps = {
  searchParams: Promise<{ reason?: string }>;
};

export default async function AdminLoginPage({ searchParams }: AdminLoginPageProps) {
  const [state, params] = await Promise.all([getCurrentAdminAuthState(), searchParams]);

  if (state.status === "authorized") redirect("/admin");
  if (state.status === "mfa_required") redirect("/admin/mfa");

  const initialMessage =
    params.reason === "session_expired"
      ? "관리자 세션이 만료되었습니다. 다시 로그인해 주세요."
      : params.reason === "forbidden"
        ? "활성 관리자 계정으로 로그인해 주세요."
        : state.status === "unavailable"
          ? "현재 인증 상태를 확인할 수 없습니다. 잠시 후 다시 시도해 주세요."
          : "";

  return (
    <main className={styles.authMain}>
      <section className={styles.authCard}>
        <p className={styles.eyebrow}>ALPHA-CHI EVENT POS</p>
        <h1>관리자 로그인</h1>
        <p className={styles.muted}>등록된 관리자 이메일과 비밀번호를 입력하세요.</p>
        <AdminLoginForm initialMessage={initialMessage} />
      </section>
    </main>
  );
}
