import styles from "./page.module.css";

export default function LoadingTables() {
  return (
    <main className={styles.loading} aria-busy="true">
      <p>테이블 현황을 불러오는 중…</p>
    </main>
  );
}
