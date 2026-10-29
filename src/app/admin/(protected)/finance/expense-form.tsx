"use client";
import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import styles from "../../admin.module.css";

export function ExpenseForm() {
  const router = useRouter(); const [message,setMessage]=useState(""); const [pending,setPending]=useState(false);
  const retryKey = useRef<string | null>(null);
  async function submit(formData: FormData) {
    setPending(true); setMessage("");
    const idempotencyKey = retryKey.current ?? crypto.randomUUID();
    retryKey.current = idempotencyKey;
    try {
      const response=await fetch("/api/admin/expenses",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({
        description:formData.get("description"), amount:Number(formData.get("amount")), incurredAt:formData.get("incurredAt"), idempotencyKey,
      })});
      const body=await response.json().catch(()=>({})) as { error?: string };
      if(!response.ok){setMessage(body.error??"기록하지 못했습니다.");return;}
      retryKey.current = null; setMessage("비용을 기록했습니다."); router.refresh();
    } catch {
      setMessage("네트워크 연결을 확인한 뒤 같은 비용 기록을 다시 시도해 주세요.");
    } finally {
      setPending(false);
    }
  }
  return <form className={styles.form} action={submit} onChange={() => { retryKey.current = null; }}>
    <label>설명<input name="description" minLength={2} maxLength={200} required /></label>
    <label>금액<input name="amount" type="number" min={1} max={100000000} required /></label>
    <label>발생 시각<input name="incurredAt" type="datetime-local" required /></label>
    <button className={styles.primaryButton} disabled={pending}>{pending?"기록 중…":"비용 기록"}</button>
    {message&&<p className={styles.status}>{message}</p>}
  </form>;
}
