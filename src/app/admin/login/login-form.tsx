"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import styles from "../admin.module.css";

type LoginResponse = {
  error?: string;
  nextStep?: "complete" | "mfa_enroll" | "mfa_verify";
};

export function AdminLoginForm({ initialMessage = "" }: { initialMessage?: string }) {
  const router = useRouter();
  const [message, setMessage] = useState(initialMessage);
  const [pending, setPending] = useState(false);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    setMessage("");

    const form = new FormData(event.currentTarget);

    try {
      const response = await fetch("/api/auth/admin/login", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          email: form.get("email"),
          password: form.get("password"),
        }),
      });
      const result = (await response.json()) as LoginResponse;

      if (response.ok && result.nextStep === "complete") {
        router.replace("/admin");
        router.refresh();
        return;
      }
      if (response.ok && (result.nextStep === "mfa_enroll" || result.nextStep === "mfa_verify")) {
        router.replace("/admin/mfa");
        router.refresh();
        return;
      }

      setMessage(result.error ?? "관리자 로그인에 실패했습니다.");
    } catch {
      setMessage("관리자 로그인 서버에 연결할 수 없습니다.");
    } finally {
      setPending(false);
    }
  }

  return (
    <form method="post" onSubmit={onSubmit} className={styles.form}>
      <label>
        관리자 이메일
        <input name="email" type="email" autoComplete="username" maxLength={254} required />
      </label>
      <label>
        비밀번호
        <input
          name="password"
          type="password"
          autoComplete="current-password"
          maxLength={1024}
          required
        />
      </label>
      <button className={styles.primaryButton} type="submit" disabled={pending}>
        {pending ? "확인 중…" : "관리자 로그인"}
      </button>
      {message && (
        <p className={styles.status} role="status">
          {message}
        </p>
      )}
    </form>
  );
}
