"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import styles from "../../admin.module.css";

const CONFIRM_TEXT = "초기화";

async function downloadFile(url: string, fallbackName: string) {
  const response = await fetch(url, { cache: "no-store" });
  if (!response.ok) throw new Error("download failed");
  const disposition = response.headers.get("content-disposition") ?? "";
  const name = /filename="([^"]+)"/.exec(disposition)?.[1] ?? fallbackName;
  const href = URL.createObjectURL(await response.blob());
  const link = document.createElement("a");
  link.href = href;
  link.download = name;
  document.body.append(link);
  link.click();
  link.remove();
  URL.revokeObjectURL(href);
}

export function ResetPanel({ total }: { total: number }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [backupDone, setBackupDone] = useState(false);
  const [confirmText, setConfirmText] = useState("");
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");

  function close() {
    if (pending) return;
    setOpen(false);
    setBackupDone(false);
    setConfirmText("");
  }

  async function backup() {
    setPending(true);
    setMessage("");
    try {
      await downloadFile("/api/admin/test-data-reset/backup", "alpha-chi-data-backup.json");
      setBackupDone(true);
    } catch {
      setMessage("백업 파일을 만들지 못했습니다. 초기화를 진행하지 마세요.");
    } finally {
      setPending(false);
    }
  }

  async function reset() {
    if (!backupDone || confirmText !== CONFIRM_TEXT || pending) return;
    setPending(true);
    setMessage("");
    try {
      const response = await fetch("/api/admin/test-data-reset", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ confirmText }),
      });
      const body = (await response.json().catch(() => ({}))) as { error?: string; archiveId?: string; rowCounts?: Record<string, number> };
      if (!response.ok || !body.archiveId) {
        setMessage(body.error ?? "초기화하지 못했습니다. 데이터는 변경되지 않았습니다.");
        return;
      }
      const deleted = Object.values(body.rowCounts ?? {}).reduce((sum, value) => sum + value, 0);
      // The server already stored this backup; also save it as a file.
      await downloadFile(`/api/admin/test-data-reset/archives/${body.archiveId}`, "alpha-chi-reset-backup.json").catch(() => undefined);
      setOpen(false);
      setBackupDone(false);
      setConfirmText("");
      setMessage(`초기화 완료: ${deleted.toLocaleString("ko-KR")}건을 지웠습니다. 백업은 아래 기록에서도 받을 수 있습니다.`);
      router.refresh();
    } catch {
      setMessage("연결이 끊겼습니다. 새로고침 후 백업 기록과 남은 건수를 확인해 주세요.");
    } finally {
      setPending(false);
    }
  }

  return (
    <>
      <button type="button" className={styles.dangerButton} disabled={total === 0} onClick={() => { setMessage(""); setOpen(true); }}>
        {total === 0 ? "지울 테스트 데이터 없음" : "테스트 데이터 초기화…"}
      </button>
      {message ? <p className={styles.status} role="status">{message}</p> : null}

      {open ? (
        <div className={styles.modalBackdrop} role="presentation" onClick={close}>
          <div className={styles.modal} role="dialog" aria-modal="true" aria-labelledby="reset-dialog-title" onClick={(event) => event.stopPropagation()}>
            <h2 id="reset-dialog-title">정말 초기화할까요?</h2>
            <p>{total.toLocaleString("ko-KR")}건의 주문·매출·코인·회차 기록이 삭제되고 되돌릴 수 없습니다. 영업 중인 테이블 기록도 함께 지워집니다.</p>
            <ol className={styles.resetSteps}>
              <li>
                <span>지울 데이터를 파일로 백업</span>
                <button type="button" className={styles.secondaryButton} onClick={backup} disabled={pending}>
                  {backupDone ? "백업 완료 ✓ (다시 받기)" : "백업 파일 내려받기"}
                </button>
              </li>
              <li>
                <label>
                  확인을 위해 <strong>{CONFIRM_TEXT}</strong>를 입력하세요
                  <input value={confirmText} onChange={(event) => setConfirmText(event.target.value)} autoComplete="off" disabled={!backupDone || pending} placeholder={CONFIRM_TEXT} />
                </label>
              </li>
            </ol>
            <div className={styles.modalActions}>
              <button type="button" className={styles.secondaryButton} onClick={close} disabled={pending}>취소</button>
              <button type="button" className={styles.dangerButton} onClick={reset} disabled={!backupDone || confirmText !== CONFIRM_TEXT || pending}>
                {pending ? "처리 중…" : "초기화 실행"}
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </>
  );
}
