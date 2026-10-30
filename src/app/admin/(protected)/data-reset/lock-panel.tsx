"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import styles from "../../admin.module.css";

const LOCK_TEXT = "운영 전환";

export function LockPanel() {
  const router = useRouter();
  const [text, setText] = useState("");
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");

  async function lock() {
    if (text !== LOCK_TEXT || pending) return;
    if (!window.confirm("초기화 기능을 잠그면 이 화면에서 다시 열 수 없습니다. 잠글까요?")) return;
    setPending(true);
    setMessage("");
    try {
      const response = await fetch("/api/admin/test-data-reset/lock", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ confirmText: text }),
      });
      const body = (await response.json().catch(() => ({}))) as { error?: string };
      if (!response.ok) { setMessage(body.error ?? "잠그지 못했습니다."); return; }
      router.refresh();
    } catch {
      setMessage("연결을 확인한 뒤 다시 시도해 주세요.");
    } finally {
      setPending(false);
    }
  }

  return (
    <div className={styles.form}>
      <label>
        <span><strong>{LOCK_TEXT}</strong>을 입력하세요</span>
        <input value={text} onChange={(event) => setText(event.target.value)} autoComplete="off" placeholder={LOCK_TEXT} />
      </label>
      <button type="button" className={styles.secondaryButton} onClick={lock} disabled={text !== LOCK_TEXT || pending}>
        {pending ? "잠그는 중…" : "초기화 기능 잠그기"}
      </button>
      {message ? <p className={styles.error}>{message}</p> : null}
    </div>
  );
}
