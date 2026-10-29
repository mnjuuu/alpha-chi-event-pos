"use client";

import styles from "./page.module.css";

export default function TablesError({ reset }: { error: Error & { digest?: string }; reset: () => void }) {
  return (
    <main className={styles.loading}>
      <p>테이블 현황을 불러오지 못했습니다.</p>
      <button type="button" onClick={reset}>
        다시 시도
      </button>
    </main>
  );
}
