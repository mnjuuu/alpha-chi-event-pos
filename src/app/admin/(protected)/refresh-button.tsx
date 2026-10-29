"use client";

import { useRouter } from "next/navigation";
import { useTransition } from "react";
import styles from "../admin.module.css";

export function AdminRefreshButton() {
  const router = useRouter();
  const [pending, startTransition] = useTransition();

  return (
    <button
      className={styles.secondaryButton}
      type="button"
      disabled={pending}
      onClick={() => startTransition(() => router.refresh())}
    >
      {pending ? "새로고침 중…" : "현황 새로고침"}
    </button>
  );
}
