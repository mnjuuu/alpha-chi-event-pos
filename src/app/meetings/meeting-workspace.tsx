"use client";

import Link from "next/link";
import { useRef, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import type { MeetingDashboardData, MeetingReservation, MeetingStatus } from "@/lib/meetings/data";
import { formatWon } from "@/lib/tables/model";
import styles from "./meetings.module.css";

const STATUS_LABELS: Record<MeetingStatus, string> = {
  CONFIRMED: "예약 확정", MENU_CONFIRMED: "메뉴 확정", KITCHEN_NOTIFIED: "주방 전달",
  SETUP_COMPLETE: "세팅 완료", SEATED: "입장", CLOSED: "마감", CANCELLED: "취소",
};

function slotOf(startsAt: string) {
  return new Intl.DateTimeFormat("ko-KR", { timeZone: "Asia/Seoul", hour: "2-digit", minute: "2-digit", hour12: false }).format(new Date(startsAt));
}

function ReservationCard({ reservation }: { reservation: MeetingReservation }) {
  const router = useRouter();
  const [amount, setAmount] = useState(String(reservation.depositAmount));
  const [confirmed, setConfirmed] = useState(reservation.depositConfirmed);
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");
  const keys = useRef(new Map<string, string>());

  async function action(path: string, name: string, body: Record<string, unknown>) {
    if (pending) return;
    const key = keys.current.get(name) ?? crypto.randomUUID();
    keys.current.set(name, key); setPending(true); setMessage("");
    try {
      const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ ...body, idempotencyKey: key }) });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) { setMessage(result.error ?? "처리하지 못했습니다."); return; }
      keys.current.delete(name); setMessage("저장되었습니다."); router.refresh();
    } catch { setMessage("네트워크 연결을 확인한 뒤 다시 시도해 주세요."); }
    finally { setPending(false); }
  }

  const next = reservation.status === "MENU_CONFIRMED" ? "KITCHEN_NOTIFIED" : reservation.status === "KITCHEN_NOTIFIED" ? "SETUP_COMPLETE" : null;
  return <article className={styles.reservation}>
    <header><div><strong>{reservation.tableCode} · {reservation.guestDisplayName}</strong><span>{reservation.partySize}명</span></div><b>{STATUS_LABELS[reservation.status]}</b></header>
    <ul>{[...reservation.items].sort((a, b) => a.role.localeCompare(b.role)).map((item) => <li key={item.role}><span>{item.role}</span>{item.name} <small>{formatWon(item.referencePrice)} 기준</small></li>)}</ul>
    {!(["SEATED", "CLOSED", "CANCELLED"] as MeetingStatus[]).includes(reservation.status) ? <div className={styles.deposit}>
      <label>총 선입금액<input type="number" min="0" step="100" value={amount} onChange={(event) => setAmount(event.target.value)} /></label>
      <label className={styles.check}><input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} /> 실제 입금 확인</label>
      <button type="button" disabled={pending || !Number.isInteger(Number(amount)) || Number(amount) < 0} onClick={() => action("/api/meetings/deposit", "deposit", { meetingReservationId: reservation.id, depositAmount: Number(amount), depositConfirmed: confirmed })}>선입금 저장</button>
    </div> : <p className={styles.depositSummary}>선입금 {formatWon(reservation.depositAmount)} · {reservation.depositConfirmed ? "확인됨" : "미확인"}</p>}
    <div className={styles.actions}>
      {next ? <button type="button" disabled={pending} onClick={() => action("/api/meetings/status", next, { meetingReservationId: reservation.id, targetStatus: next })}>{next === "KITCHEN_NOTIFIED" ? "주방 전달 완료" : "음식 세팅 완료"}</button> : null}
      {reservation.status === "SETUP_COMPLETE" ? <button type="button" disabled={pending} onClick={() => action("/api/meetings/seat", "seat", { meetingReservationId: reservation.id })}>팀 입장 처리</button> : null}
      {reservation.status === "SEATED" && reservation.activeSessionId ? <Link href={`/tables/${reservation.tableCode}/order`}>추가 주문 · 제공 현황</Link> : null}
    </div>
    {message ? <p role="status" className={styles.message}>{message}</p> : null}
  </article>;
}

export function MeetingWorkspace({ data }: { data: MeetingDashboardData }) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");
  const retryKey = useRef<string | null>(null);
  const [form, setForm] = useState({ table: data.tables[0]?.id ?? "", slot: "19:00", name: "", party: "4", deposit: "0", confirmed: false, soup: data.foodMenus[0]?.id ?? "", main: data.foodMenus[0]?.id ?? "", side: data.foodMenus[0]?.id ?? "" });

  async function submit(event: FormEvent) {
    event.preventDefault(); if (pending) return;
    const key = retryKey.current ?? crypto.randomUUID(); retryKey.current = key; setPending(true); setMessage("");
    try {
      const response = await fetch("/api/meetings", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ physicalTableId: form.table, slot: form.slot, guestDisplayName: form.name, partySize: Number(form.party), depositAmount: Number(form.deposit), depositConfirmed: form.confirmed, soupMenuItemId: form.soup, mainMenuItemId: form.main, sideMenuItemId: form.side, idempotencyKey: key }) });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) { setMessage(result.error ?? "예약을 저장하지 못했습니다."); return; }
      retryKey.current = null; setForm((current) => ({ ...current, name: "", deposit: "0", confirmed: false })); setMessage("예약과 사전 메뉴가 저장되었습니다."); router.refresh();
    } catch { setMessage("네트워크 연결을 확인한 뒤 같은 예약을 다시 시도해 주세요."); }
    finally { setPending(false); }
  }

  const menuOptions = data.foodMenus.map((menu) => <option key={menu.id} value={menu.id}>{menu.name}</option>);
  return <div className={styles.layout}>
    <section className={styles.createCard}>
      <h2>예약 등록</h2>
      <form onSubmit={submit}>
        <label>테이블<select value={form.table} onChange={(e) => { retryKey.current = null; setForm((current) => ({ ...current, table: e.target.value })); }}>{data.tables.map((table) => <option key={table.id} value={table.id}>{table.code}</option>)}</select></label>
        <label>시간<select value={form.slot} onChange={(e) => { retryKey.current = null; setForm((current) => ({ ...current, slot: e.target.value })); }}><option>19:00</option><option>21:00</option><option>23:00</option></select></label>
        <label>예약 표시명<input required maxLength={100} value={form.name} onChange={(e) => { retryKey.current = null; setForm((current) => ({ ...current, name: e.target.value })); }} /></label>
        <label>인원<input type="number" min="1" max="8" required value={form.party} onChange={(e) => setForm((current) => ({ ...current, party: e.target.value }))} /></label>
        <label>총 선입금액<input type="number" min="0" step="100" required value={form.deposit} onChange={(e) => setForm((current) => ({ ...current, deposit: e.target.value }))} /></label>
        <label className={styles.check}><input type="checkbox" checked={form.confirmed} onChange={(e) => setForm((current) => ({ ...current, confirmed: e.target.checked }))} /> 실제 입금 확인</label>
        <label>국물 메뉴<select value={form.soup} onChange={(e) => setForm((current) => ({ ...current, soup: e.target.value }))}>{menuOptions}</select></label>
        <label>메인 메뉴<select value={form.main} onChange={(e) => setForm((current) => ({ ...current, main: e.target.value }))}>{menuOptions}</select></label>
        <label>사이드 메뉴<select value={form.side} onChange={(e) => setForm((current) => ({ ...current, side: e.target.value }))}>{menuOptions}</select></label>
        <button type="submit" disabled={pending || !form.table || !form.name.trim()}>{pending ? "저장 중…" : "예약 · 메뉴 확정"}</button>
      </form>
      {message ? <p role="status" className={styles.message}>{message}</p> : null}
    </section>
    <section className={styles.board}>
      {["19:00", "21:00", "23:00"].map((slot) => <div key={slot} className={styles.slot}>
        <h2>{slot} 준비 현황</h2>
        {data.reservations.filter((item) => slotOf(item.startsAt) === slot).length ? data.reservations.filter((item) => slotOf(item.startsAt) === slot).map((item) => <ReservationCard key={item.id} reservation={item} />) : <p className={styles.empty}>등록된 예약이 없습니다.</p>}
      </div>)}
    </section>
  </div>;
}
