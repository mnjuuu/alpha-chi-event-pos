export const TABLE_STATUSES = ["EMPTY", "RESERVED", "OCCUPIED", "CHECKOUT_PENDING"] as const;

export type TableDisplayStatus = (typeof TABLE_STATUSES)[number];
export type TableKind = "GENERAL" | "MEETING";
export type TableFulfillmentStatus = "EMPTY" | "COMPLETE" | "PENDING";

export type TableOverview = {
  id: string;
  code: string;
  label: string;
  zone: string;
  kind: TableKind;
  capacity: number;
  isActive: boolean;
  x: number;
  y: number;
  width: number;
  height: number;
  activeSessionId: string | null;
  activeSessionStatus: "OPEN" | "CHECKOUT_PENDING" | null;
  openedAt: string | null;
  unpaidAmount: number;
  coinBalance: number;
  sessionRound: number | null;
  nextReservationId: string | null;
  nextReservationAt: string | null;
  displayStatus: TableDisplayStatus;
  fulfillmentStatus: TableFulfillmentStatus;
};

export type TableOverviewRow = {
  id: string;
  code: string;
  label: string;
  zone: string;
  kind: TableKind;
  capacity: number;
  is_active: boolean;
  x: number | string;
  y: number | string;
  width: number | string;
  height: number | string;
  active_session_id: string | null;
  active_session_status: "OPEN" | "CHECKOUT_PENDING" | null;
  opened_at: string | null;
  unpaid_amount: number;
  coin_balance: number;
  session_round: number | null;
  next_reservation_id: string | null;
  next_reservation_at: string | null;
  display_status: string;
};

function isTableStatus(value: string): value is TableDisplayStatus {
  return TABLE_STATUSES.some((status) => status === value);
}

export function mapTableOverview(row: TableOverviewRow, fulfillmentStatus: TableFulfillmentStatus = "EMPTY"): TableOverview {
  if (!isTableStatus(row.display_status)) {
    throw new Error(`Unknown table display status: ${row.display_status}`);
  }

  return {
    id: row.id,
    code: row.code,
    label: row.label,
    zone: row.zone,
    kind: row.kind,
    capacity: row.capacity,
    isActive: row.is_active,
    x: Number(row.x),
    y: Number(row.y),
    width: Number(row.width),
    height: Number(row.height),
    activeSessionId: row.active_session_id,
    activeSessionStatus: row.active_session_status,
    openedAt: row.opened_at,
    unpaidAmount: row.unpaid_amount,
    coinBalance: row.coin_balance,
    sessionRound: row.session_round,
    nextReservationId: row.next_reservation_id,
    nextReservationAt: row.next_reservation_at,
    displayStatus: row.display_status,
    fulfillmentStatus,
  };
}

export const STATUS_META: Record<TableDisplayStatus, { label: string; symbol: string }> = {
  EMPTY: { label: "비어 있음", symbol: "○" },
  RESERVED: { label: "예약", symbol: "◇" },
  OCCUPIED: { label: "이용 중", symbol: "●" },
  CHECKOUT_PENDING: { label: "결제 대기", symbol: "!" },
};

const wonFormatter = new Intl.NumberFormat("ko-KR");
const reservationFormatter = new Intl.DateTimeFormat("ko-KR", {
  timeZone: "Asia/Seoul",
  month: "numeric",
  day: "numeric",
  hour: "2-digit",
  minute: "2-digit",
  hour12: false,
});

export function formatWon(amount: number): string {
  return `${wonFormatter.format(amount)}원`;
}

export function formatCompactWon(amount: number): string {
  return `₩${wonFormatter.format(amount)}`;
}

export function formatElapsedTime(openedAt: string | null, nowMs: number): string {
  if (!openedAt) return "-";
  const openedAtMs = new Date(openedAt).getTime();
  if (!Number.isFinite(openedAtMs)) return "-";
  const totalMinutes = Math.max(0, Math.floor((nowMs - openedAtMs) / 60_000));
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  return hours > 0 ? `${hours}h ${minutes}m` : `${minutes}m`;
}

export function formatReservationTime(value: string | null): string | null {
  if (!value) return null;
  return reservationFormatter.format(new Date(value));
}

/** "1" → "1번", non-numeric labels (M01) stay as they are. */
export function tableDisplayName(label: string): string {
  return /^\d+$/.test(label) ? `${label}번` : label;
}

/** Numbered tables first in numeric order, then the rest (meeting tables) by label. */
export function compareTableLabels(a: { label: string }, b: { label: string }): number {
  const an = /^\d+$/.test(a.label) ? Number(a.label) : Number.POSITIVE_INFINITY;
  const bn = /^\d+$/.test(b.label) ? Number(b.label) : Number.POSITIVE_INFINITY;
  return an !== bn ? an - bn : a.label.localeCompare(b.label);
}

/** Tables 14–21 are round tables on the floor plan. */
export function isRoundTable(table: { kind: TableKind; label: string }): boolean {
  if (table.kind !== "GENERAL" || !/^\d+$/.test(table.label)) return false;
  const n = Number(table.label);
  return n >= 14 && n <= 21;
}
