"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";

async function postJson(path: string, body: Record<string, unknown>) {
  try {
    const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    const result = (await response.json().catch(() => ({}))) as { error?: string };
    return response.ok ? null : result.error ?? "처리하지 못했습니다.";
  } catch {
    return "네트워크 연결을 확인한 후 다시 시도해 주세요.";
  }
}

/** Leaves checkout without paying: the table goes back to 이용 중. */
export function CancelCheckoutButton({
  tableSessionId, href, label = "결제 취소 · 이용 중으로 되돌리기", className, errorClassName,
}: { tableSessionId: string; href: string; label?: string; className?: string; errorClassName?: string }) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");

  async function cancel() {
    if (pending) return;
    setPending(true); setError("");
    const message = await postJson("/api/checkout/reopen", { tableSessionId, reason: "결제 취소 (결제하지 않고 나감)" });
    setPending(false);
    if (message) { setError(message); return; }
    router.push(href); router.refresh();
  }

  return <>
    <button className={className} type="button" onClick={cancel} disabled={pending}>
      {pending ? "되돌리는 중…" : label}
    </button>
    {error ? <p className={errorClassName} role="alert">{error}</p> : null}
  </>;
}

/** Cancels a seating opened by mistake. Only works while nothing was ordered. */
export function CancelSeatingButton({ tableSessionId, tableName, className, errorClassName }: {
  tableSessionId: string; tableName: string; className?: string; errorClassName?: string;
}) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");

  async function cancel() {
    if (pending) return;
    if (!window.confirm(`${tableName} 착석을 취소할까요? 빈 테이블로 돌아갑니다.`)) return;
    setPending(true); setError("");
    const message = await postJson("/api/table-sessions/cancel", { tableSessionId });
    setPending(false);
    if (message) { setError(message); return; }
    router.push("/tables"); router.refresh();
  }

  return <>
    <button className={className} type="button" onClick={cancel} disabled={pending}>
      {pending ? "취소 중…" : "착석 취소 (잘못 입력)"}
    </button>
    {error ? <p className={errorClassName} role="alert">{error}</p> : null}
  </>;
}
