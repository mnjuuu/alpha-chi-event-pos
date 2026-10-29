import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";
import type { MeetingSlot } from "./input";

export class MeetingOperationError extends Error {
  constructor(public readonly status: number, message: string) { super(message); }
}

type RpcError = { code?: string; message?: string } | null;

function mapped(error: RpcError, fallback: string) {
  const message = error?.message ?? "";
  if (message.includes("time slot is already reserved")) return new MeetingOperationError(409, "이미 예약된 테이블·시간대입니다.");
  if (message.includes("previous meeting reservation")) return new MeetingOperationError(409, "이전 예약팀을 먼저 마감해 주세요.");
  if (message.includes("setup must be complete")) return new MeetingOperationError(409, "음식 세팅 완료 후 입장 처리할 수 있습니다.");
  if (message.includes("status transition")) return new MeetingOperationError(409, "미팅 준비 상태를 순서대로 처리해 주세요.");
  if (message.includes("active session") || message.includes("waiting for checkout")) return new MeetingOperationError(409, "현재 미팅 테이블 상태에서 처리할 수 없습니다.");
  if (message.includes("bank transfer confirmation")) return new MeetingOperationError(400, "추가 주문금의 계좌이체 입금을 확인해 주세요.");
  if (message.includes("changed during checkout")) return new MeetingOperationError(409, "결제 중 주문이 변경되었습니다. 새로고침 후 다시 확인해 주세요.");
  if (error?.code === "P0002") return new MeetingOperationError(404, "미팅 예약을 찾을 수 없습니다.");
  if (error?.code === "22023") return new MeetingOperationError(400, "예약 입력값을 확인해 주세요.");
  if (error?.code === "23505") return new MeetingOperationError(409, "이미 처리된 요청입니다.");
  return new MeetingOperationError(500, fallback);
}

async function rpc(name: string, args: Record<string, unknown>, fallback: string) {
  const { data, error } = await createAdminClient().rpc(name, args);
  if (error) throw mapped(error, fallback);
  const row = (data as Record<string, unknown>[] | null)?.[0];
  if (!row) throw new MeetingOperationError(500, `${fallback} 결과를 확인하지 못했습니다.`);
  return row;
}

const SLOT_TIMESTAMPS: Record<MeetingSlot, string> = {
  "19:00": "2026-10-30T19:00:00+09:00",
  "21:00": "2026-10-30T21:00:00+09:00",
  "23:00": "2026-10-30T23:00:00+09:00",
};

export function createMeeting(input: {
  physicalTableId: string; slot: MeetingSlot; guestDisplayName: string; partySize: number;
  depositAmount: number; depositConfirmed: boolean; soupMenuItemId: string;
  mainMenuItemId: string; sideMenuItemId: string; idempotencyKey: string;
}, staffId: string) {
  return rpc("create_meeting_reservation", {
    p_physical_table_id: input.physicalTableId,
    p_starts_at: SLOT_TIMESTAMPS[input.slot],
    p_guest_display_name: input.guestDisplayName,
    p_party_size: input.partySize,
    p_deposit_amount: input.depositAmount,
    p_deposit_confirmed: input.depositConfirmed,
    p_items: [
      { menu_item_id: input.soupMenuItemId, menu_role: "SOUP" },
      { menu_item_id: input.mainMenuItemId, menu_role: "MAIN" },
      { menu_item_id: input.sideMenuItemId, menu_role: "SIDE" },
    ],
    p_staff_id: staffId,
    p_idempotency_key: input.idempotencyKey,
  }, "미팅 예약 저장 중 오류가 발생했습니다.");
}

export const updateMeetingDeposit = (reservationId: string, amount: number, confirmed: boolean, key: string, staffId: string) =>
  rpc("update_meeting_deposit", { p_meeting_reservation_id: reservationId, p_deposit_amount: amount, p_deposit_confirmed: confirmed, p_staff_id: staffId, p_idempotency_key: key }, "선입금 저장 중 오류가 발생했습니다.");

export const advanceMeeting = (reservationId: string, status: "KITCHEN_NOTIFIED" | "SETUP_COMPLETE", key: string, staffId: string) =>
  rpc("advance_meeting_reservation", { p_meeting_reservation_id: reservationId, p_target_status: status, p_staff_id: staffId, p_idempotency_key: key }, "미팅 준비 상태 저장 중 오류가 발생했습니다.");

export const seatMeeting = (reservationId: string, key: string, staffId: string) =>
  rpc("seat_meeting_reservation", { p_meeting_reservation_id: reservationId, p_staff_id: staffId, p_idempotency_key: key }, "미팅 입장 처리 중 오류가 발생했습니다.");

export const beginMeetingCheckout = (sessionId: string, staffId: string) =>
  rpc("begin_meeting_checkout", { p_table_session_id: sessionId, p_staff_id: staffId }, "미팅 마감 시작 중 오류가 발생했습니다.");

export const completeMeetingCheckout = (sessionId: string, version: number, confirmed: boolean, key: string, staffId: string) =>
  rpc("complete_meeting_checkout", { p_table_session_id: sessionId, p_expected_version: version, p_transfer_confirmed: confirmed, p_staff_id: staffId, p_idempotency_key: key }, "미팅 마감 중 오류가 발생했습니다.");
