import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";
import { retryIdempotentRpc } from "@/lib/supabase/idempotent-rpc";
import type { SetMenuOptions } from "@/lib/orders/options";

export class CheckoutOperationError extends Error {
  constructor(public readonly status: number, message: string) { super(message); }
}

type RpcError = { code?: string; message?: string } | null;

function mapped(error: RpcError, fallback: string) {
  const message = error?.message ?? "";
  if (message.includes("changed during checkout")) return new CheckoutOperationError(409, "결제 정보가 변경되었습니다. 새로고침 후 다시 확인해 주세요.");
  if (message.includes("two eligible liquor")) return new CheckoutOperationError(409, "확정된 소주·맥주가 합계 2병 이상 필요합니다.");
  if (message.includes("jackpot already applied")) return new CheckoutOperationError(409, "잭팟 777은 이미 적용되었습니다.");
  if (message.includes("jackpot already covers") || message.includes("jackpot cannot combine")) return new CheckoutOperationError(409, "잭팟 777과 소주·맥주 2병 서비스는 함께 적용할 수 없습니다.");
  if (message.includes("jackpot requires")) return new CheckoutOperationError(409, "확정된 소주·병맥주 주문이 없습니다.");
  if (message.includes("member benefit already")) return new CheckoutOperationError(409, "회원 혜택은 한 가지만 적용할 수 있습니다.");
  if (message.includes("physical coin reclaim confirmation")) return new CheckoutOperationError(409, "실물 코인 회수를 완료한 후 직원이 확인해 주세요.");
  if (message.includes("no physical coin reclaim")) return new CheckoutOperationError(409, "회수할 실물 코인이 없습니다.");
  if (message.includes("exceeds eligible")) return new CheckoutOperationError(409, "이미 주문 수량만큼 코인이 지급되었습니다.");
  if (message.includes("cannot be cancelled")) return new CheckoutOperationError(409, "주문·결제·코인 기록이 있는 회차는 착석 취소할 수 없습니다. 주문을 먼저 취소해 주세요.");
  if (message.includes("not open") || message.includes("checkout pending") || message.includes("waiting for checkout")) {
    return new CheckoutOperationError(409, "현재 테이블 상태에서는 이 작업을 할 수 없습니다.");
  }
  if (error?.code === "P0002") return new CheckoutOperationError(404, "이용 회차 또는 주문을 찾을 수 없습니다.");
  if (error?.code === "22023") return new CheckoutOperationError(400, "입력값과 현재 처리 가능 수량을 확인해 주세요.");
  if (error?.code === "23505") return new CheckoutOperationError(409, "이미 처리된 요청입니다.");
  return new CheckoutOperationError(500, fallback);
}

async function rpc(name: string, args: Record<string, unknown>, fallback: string) {
  const admin = createAdminClient();
  const operation = () => admin.rpc(name, args);
  const { data, error } =
    typeof args.p_idempotency_key === "string"
      ? await retryIdempotentRpc(operation)
      : await operation();
  if (error) throw mapped(error, fallback);
  const row = (data as Record<string, unknown>[] | null)?.[0];
  if (!row) throw new CheckoutOperationError(500, `${fallback} 결과를 확인하지 못했습니다.`);
  return row;
}

export const beginCheckout = (tableSessionId: string, staffId: string) =>
  rpc("begin_checkout", { p_table_session_id: tableSessionId, p_staff_id: staffId }, "결제 시작 중 오류가 발생했습니다.");

export const reopenCheckout = (tableSessionId: string, reason: string, staffId: string) =>
  rpc("reopen_checkout", { p_table_session_id: tableSessionId, p_staff_id: staffId, p_reason: reason }, "결제 대기 해제 중 오류가 발생했습니다.");

export const cancelEmptySeating = (tableSessionId: string, staffId: string) =>
  rpc("cancel_empty_table_session", { p_table_session_id: tableSessionId, p_staff_id: staffId }, "착석 취소 중 오류가 발생했습니다.");

export const applyJackpot777 = (tableSessionId: string, idempotencyKey: string, staffId: string) =>
  rpc("apply_jackpot_777", { p_table_session_id: tableSessionId, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "잭팟 777 적용 중 오류가 발생했습니다.");

export const cancelItemsInCheckout = (
  input: { tableSessionId: string; items: { orderItemId: string; quantity: number }[]; reasonCode: string; reasonDetail: string | null; idempotencyKey: string },
  staffId: string,
) =>
  rpc("cancel_items_in_checkout", {
    p_table_session_id: input.tableSessionId, p_staff_id: staffId, p_items: input.items,
    p_reason_code: input.reasonCode, p_reason_detail: input.reasonDetail, p_idempotency_key: input.idempotencyKey,
  }, "결제 화면 메뉴 취소 중 오류가 발생했습니다.");

export const applyLiquorService = (tableSessionId: string, idempotencyKey: string, staffId: string) =>
  rpc("apply_member_liquor_service", { p_table_session_id: tableSessionId, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "회원 혜택 적용 중 오류가 발생했습니다.");

export const applyMemberPercentDiscount = (tableSessionId: string, idempotencyKey: string, staffId: string) =>
  rpc("apply_member_percent_discount", { p_table_session_id: tableSessionId, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "10% 회원 할인 적용 중 오류가 발생했습니다.");

export const confirmLiquorCoinReclaim = (benefitApplicationId: string, idempotencyKey: string, staffId: string) =>
  rpc("confirm_member_liquor_coin_reclaim", { p_benefit_application_id: benefitApplicationId, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "실물 코인 회수 확인 중 오류가 발생했습니다.");

export const issueCoins = (orderItemId: string, quantity: number, idempotencyKey: string, staffId: string) =>
  rpc("record_coin_issue", { p_order_item_id: orderItemId, p_quantity: quantity, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "코인 지급 중 오류가 발생했습니다.");

export const adjustCoins = (tableSessionId: string, delta: number, reason: string, idempotencyKey: string, staffId: string) =>
  rpc("adjust_coins", { p_table_session_id: tableSessionId, p_delta: delta, p_reason: reason, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "코인 조정 중 오류가 발생했습니다.");

export const redeemCoins = (tableSessionId: string, menuItemId: string, quantity: number, options: SetMenuOptions | undefined, idempotencyKey: string, staffId: string) =>
  rpc("redeem_coins_with_options", { p_table_session_id: tableSessionId, p_menu_item_id: menuItemId, p_quantity: quantity, p_options: options ?? null, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "코인 교환 중 오류가 발생했습니다.");

export const completeCheckout = (tableSessionId: string, expectedVersion: number, idempotencyKey: string, staffId: string) =>
  rpc("complete_checkout", { p_table_session_id: tableSessionId, p_expected_version: expectedVersion, p_transfer_confirmed: true, p_staff_id: staffId, p_idempotency_key: idempotencyKey }, "결제 완료 중 오류가 발생했습니다.");
