import { redirect } from "next/navigation";
import Link from "next/link";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { STATUS_META } from "@/lib/tables/model";
import { getTableOverviews } from "@/lib/tables/overview";
import { LogoutButton } from "./logout-button";
import { TableMap } from "./table-map";
import styles from "./page.module.css";

export const dynamic = "force-dynamic";

export default async function TablesPage() {
  const staff = await getCurrentStaff();
  if (!staff) redirect("/login");

  const tables = await getTableOverviews();
  const counts = Object.fromEntries(
    Object.keys(STATUS_META).map((status) => [status, tables.filter((table) => table.displayStatus === status).length]),
  );

  return (
    <main className={styles.main}>
      <header className={styles.header}>
        <div>
          <p className={styles.eyebrow}>ALPHA-CHI EVENT POS</p>
          <h1>테이블 현황</h1>
          <p className={styles.welcome}>{staff.displayName}님 접속 중</p>
        </div>
        <div className={styles.headerActions}>
          <Link className={styles.meetingLink} href="/meetings">미팅 예약 · 준비</Link>
          <LogoutButton />
        </div>
      </header>

      <section className={styles.summary} aria-label="테이블 상태 요약">
        {Object.entries(STATUS_META).map(([status, meta]) => (
          <div key={status}>
            <span>{meta.label}</span>
            <strong>{counts[status] ?? 0}</strong>
          </div>
        ))}
      </section>

      <TableMap tables={tables} renderedAt={new Date().toISOString()} />
    </main>
  );
}
