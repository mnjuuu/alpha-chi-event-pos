import Link from "next/link";
import { redirect } from "next/navigation";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { getMeetingDashboardData } from "@/lib/meetings/data";
import { MeetingWorkspace } from "./meeting-workspace";
import styles from "./meetings.module.css";

export const dynamic = "force-dynamic";

export default async function MeetingsPage() {
  const staff = await getCurrentStaff();
  if (!staff) redirect("/login");
  const data = await getMeetingDashboardData();
  return <main className={styles.main}>
    <header className={styles.header}>
      <div>
        <Link href="/tables" className={styles.back}>← 테이블 현황</Link>
        <p className={styles.eyebrow}>2026.10.30 · MEETING</p>
        <h1>미팅 예약 · 준비 현황</h1>
        <p>{staff.displayName}님 · 시간대별 준비와 팀 교대를 관리합니다.</p>
      </div>
    </header>
    <MeetingWorkspace data={data} />
  </main>;
}
