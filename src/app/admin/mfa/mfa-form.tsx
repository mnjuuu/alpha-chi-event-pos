"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import styles from "../admin.module.css";

type Enrollment = {
  factorId: string;
  qrCode: string;
  secret: string;
};

export function AdminMfaForm({
  email,
  needsEnrollment,
}: {
  email: string;
  needsEnrollment: boolean;
}) {
  const router = useRouter();
  const [enrollment, setEnrollment] = useState<Enrollment | null>(null);
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);

  async function startEnrollment() {
    setPending(true);
    setMessage("");
    try {
      const response = await fetch("/api/auth/admin/mfa/enroll", { method: "POST" });
      const result = (await response.json()) as Enrollment & { error?: string };
      if (response.status === 401) {
        router.replace("/admin/login?reason=session_expired");
        return;
      }
      if (!response.ok) {
        setMessage(result.error ?? "MFA 등록을 시작하지 못했습니다.");
        return;
      }
      setEnrollment({
        factorId: result.factorId,
        qrCode: result.qrCode,
        secret: result.secret,
      });
    } catch {
      setMessage("MFA 등록 서버에 연결할 수 없습니다.");
    } finally {
      setPending(false);
    }
  }

  async function verify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    setMessage("");

    const form = new FormData(event.currentTarget);
    try {
      const response = await fetch("/api/auth/admin/mfa/verify", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          code: form.get("code"),
          factorId: enrollment?.factorId,
        }),
      });
      const result = (await response.json()) as { error?: string };
      if (response.status === 401 && result.error?.includes("만료")) {
        router.replace("/admin/login?reason=session_expired");
        return;
      }
      if (!response.ok) {
        setMessage(result.error ?? "MFA 인증에 실패했습니다.");
        return;
      }

      router.replace("/admin");
      router.refresh();
    } catch {
      setMessage("MFA 인증 서버에 연결할 수 없습니다.");
    } finally {
      setPending(false);
    }
  }

  return (
    <>
      <p className={styles.muted}>{email}</p>
      {needsEnrollment && !enrollment && (
        <button
          className={styles.primaryButton}
          type="button"
          onClick={startEnrollment}
          disabled={pending}
        >
          {pending ? "등록 준비 중…" : "인증 앱 등록 시작"}
        </button>
      )}
      {enrollment && (
        <section className={styles.qrPanel} aria-label="MFA 등록 정보">
          <strong>인증 앱으로 QR 코드를 스캔하세요.</strong>
          {/* Supabase Auth generates this short-lived TOTP enrollment data URI. */}
          <img src={enrollment.qrCode} alt="TOTP 등록 QR 코드" />
          <span>직접 입력 키</span>
          <strong className={styles.secret}>{enrollment.secret}</strong>
        </section>
      )}
      {(!needsEnrollment || enrollment) && (
        <form method="post" onSubmit={verify} className={styles.form}>
          <label>
            인증 앱의 6자리 코드
            <input
              name="code"
              type="text"
              inputMode="numeric"
              pattern="[0-9]{6}"
              minLength={6}
              maxLength={6}
              autoComplete="one-time-code"
              required
              autoFocus
            />
          </label>
          <button className={styles.primaryButton} type="submit" disabled={pending}>
            {pending ? "인증 중…" : "MFA 인증"}
          </button>
        </form>
      )}
      {message && (
        <p className={styles.error} role="alert">
          {message}
        </p>
      )}
    </>
  );
}
