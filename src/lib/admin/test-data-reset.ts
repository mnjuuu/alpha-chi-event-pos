import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";

/** Delete order of operational tables; also the key order in backups. */
export const TEST_DATA_TABLE_LABELS: Record<string, string> = {
  table_sessions: "테이블 이용 회차",
  orders: "주문",
  order_items: "주문 메뉴",
  order_item_fulfillments: "제공 기록",
  order_item_cancellation_batches: "취소 요청",
  order_item_cancellations: "취소 메뉴",
  payments: "결제(매출)",
  benefit_applications: "회원 혜택",
  benefit_allocations: "혜택 적용 메뉴",
  benefit_coin_reclaims: "쿠폰 코인 회수 확인",
  coin_transactions: "코인 원장(지급·사용·회수)",
  meeting_reservations: "미팅 예약",
  meeting_reservation_items: "미팅 예약 메뉴",
  meeting_reservation_events: "미팅 예약 이력",
};

export const RESET_CONFIRM_TEXT = "초기화";
export const LOCK_CONFIRM_TEXT = "운영 전환";

export type TestDataResetStatus = {
  locked: boolean;
  counts: Record<string, number>;
  archives: { id: string; createdAt: string; rowCounts: Record<string, number> }[];
};

export class TestDataResetError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
  }
}

function toResetError(error: { code?: string; message?: string }): TestDataResetError {
  const message = error.message ?? "";
  if (error.code === "42501") return new TestDataResetError(403, "관리자 권한이 필요합니다.");
  if (message.includes("locked")) return new TestDataResetError(409, "운영 전환으로 초기화 기능이 잠겨 있습니다.");
  if (message.includes("no test data")) return new TestDataResetError(409, "지울 테스트 데이터가 없습니다.");
  if (error.code === "22023") return new TestDataResetError(400, "확인 문구가 정확하지 않습니다.");
  if (error.code === "P0002") return new TestDataResetError(404, "백업을 찾을 수 없습니다.");
  return new TestDataResetError(500, "요청을 처리하지 못했습니다. 데이터는 변경되지 않았습니다.");
}

/** Cheap lock check for navigation (no data scan). Missing setting counts as locked. */
export async function isTestDataResetLocked(): Promise<boolean> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.from("app_settings").select("value").eq("key", "test_data_reset").maybeSingle();
  if (error || !data) return true;
  return (data.value as { locked?: boolean }).locked !== false;
}

export async function getTestDataResetStatus(): Promise<TestDataResetStatus | null> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_test_data_reset_status");
  if (error) {
    if (error.code === "42501") return null;
    throw new Error(error.message);
  }
  return data as TestDataResetStatus;
}

export async function exportCurrentTestData(): Promise<unknown> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_export_test_data");
  if (error) throw toResetError(error);
  return data;
}

export async function getTestDataArchive(archiveId: string): Promise<unknown> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_test_data_archive", { p_archive_id: archiveId });
  if (error) throw toResetError(error);
  return data;
}

export async function resetTestData(confirmText: string): Promise<{ archiveId: string; rowCounts: Record<string, number> }> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_reset_test_data", { p_confirm_text: confirmText });
  if (error) throw toResetError(error);
  const result = data as { archiveId: string; rowCounts: Record<string, number> };
  return { archiveId: result.archiveId, rowCounts: result.rowCounts };
}

export async function lockTestDataReset(confirmText: string): Promise<void> {
  const supabase = await createServerSupabaseClient();
  const { error } = await supabase.rpc("admin_lock_test_data_reset", { p_confirm_text: confirmText });
  if (error) throw toResetError(error);
}

export function backupFileName(kind: "backup" | "reset", timestamp: string): string {
  const stamp = timestamp.replace(/[^0-9]/g, "").slice(0, 14);
  return `alpha-chi-${kind === "reset" ? "reset-backup" : "data-backup"}-${stamp}.json`;
}
