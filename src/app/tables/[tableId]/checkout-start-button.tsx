"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import styles from "../page.module.css";

export function CheckoutStartButton({ tableSessionId, tableCode, tableKind }: { tableSessionId: string; tableCode: string; tableKind: "GENERAL" | "MEETING" }) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");

  async function start() {
    if (pending) return;
    setPending(true);
    setError("");
    try {
      const response = await fetch(tableKind === "MEETING" ? "/api/meetings/checkout/start" : "/api/checkout/start", {
        method: "POST", headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ tableSessionId }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) { setError(result.error ?? "결제를 시작하지 못했습니다."); return; }
      router.push(`/tables/${tableCode}/checkout`);
      router.refresh();
    } catch { setError("네트워크 연결을 확인해 주세요."); }
    finally { setPending(false); }
  }

  return <>
    <button className={styles.primaryButton} type="button" onClick={start} disabled={pending}>
      {pending ? "잠그는 중…" : "결제 시작"}
    </button>
    {error ? <p className={styles.notice} role="alert">{error}</p> : null}
  </>;
}
