"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import styles from "../page.module.css";

export function StartSessionButton({ tableId }: { tableId: string }) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");

  async function startSession() {
    if (pending) return;
    setPending(true);
    setMessage("");

    try {
      const response = await fetch("/api/table-sessions", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ tableId }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) {
        setMessage(result.error ?? "이용 회차를 시작하지 못했습니다.");
        return;
      }
      router.refresh();
    } catch {
      setMessage("네트워크 연결을 확인한 후 다시 시도해 주세요.");
    } finally {
      setPending(false);
    }
  }

  return (
    <div>
      <button className={styles.primaryButton} type="button" onClick={startSession} disabled={pending}>
        {pending ? "시작 중…" : "새 이용 회차 시작"}
      </button>
      {message && (
        <p className={styles.errorMessage} role="alert">
          {message}
        </p>
      )}
    </div>
  );
}
