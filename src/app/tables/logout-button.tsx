"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import styles from "./page.module.css";

export function LogoutButton() {
  const router = useRouter();
  const [pending, setPending] = useState(false);

  async function logout() {
    setPending(true);
    await fetch("/api/auth/logout", { method: "POST" });
    router.replace("/login");
    router.refresh();
  }

  return (
    <button className={styles.logoutButton} type="button" onClick={logout} disabled={pending}>
      {pending ? "로그아웃 중…" : "로그아웃"}
    </button>
  );
}
