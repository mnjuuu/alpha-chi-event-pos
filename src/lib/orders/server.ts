import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";
import { retryIdempotentRpc } from "@/lib/supabase/idempotent-rpc";
import { toPlaceOrderRpcItems, type CancelOrderItemsInput, type FulfillmentInput, type PlaceOrderInput } from "./input";

export class OrderOperationError extends Error {
  constructor(
    public readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

type RpcError = { code?: string; message?: string } | null;

function operationError(error: RpcError, fallback: string): OrderOperationError {
  const message = error?.message ?? "";
  if (message.includes("fulfilled order cancellation policy is unconfirmed")) {
    return new OrderOperationError(409, "이미 제공된 항목이 있어 취소할 수 없습니다. 관리자에게 확인해 주세요.");
  }
  if (message.includes("requires administrator correction") || message.includes("benefit revocation")) {
    return new OrderOperationError(409, "제공·코인·혜택 이력이 있는 메뉴입니다. 관리자 정정이 필요합니다.");
  }
  if (message.includes("table session is not open")) {
    return new OrderOperationError(409, "현재 테이블 상태에서는 주문을 변경할 수 없습니다.");
  }
  if (message.includes("exceeds remaining quantity")) {
    return new OrderOperationError(409, "남은 수량보다 많이 제공 처리할 수 없습니다.");
  }
  if (error?.code === "P0002") return new OrderOperationError(404, "주문 또는 이용 회차를 찾을 수 없습니다.");
  if (error?.code === "22023") return new OrderOperationError(400, "주문 수량과 입력값을 확인해 주세요.");
  if (error?.code === "23505") return new OrderOperationError(409, "이미 처리된 요청입니다. 화면을 새로고침해 주세요.");
  return new OrderOperationError(500, fallback);
}

export async function placeOrder(input: PlaceOrderInput, staffId: string) {
  const admin = createAdminClient();
  const args = {
    p_table_session_id: input.tableSessionId,
    p_staff_id: staffId,
    p_items: toPlaceOrderRpcItems(input.items),
    p_notes: input.notes,
    p_idempotency_key: input.idempotencyKey,
  };
  const { data, error } = await retryIdempotentRpc(() => admin.rpc("place_order", args));
  if (error) throw operationError(error, "주문 저장 중 오류가 발생했습니다.");
  const result = (data as { order_id: string; was_created: boolean }[] | null)?.[0];
  if (!result) throw new OrderOperationError(500, "주문 저장 결과를 확인하지 못했습니다.");
  return { orderId: result.order_id, wasCreated: result.was_created };
}

export async function cancelOrder(orderId: string, reason: string, staffId: string) {
  const admin = createAdminClient();
  const { data, error } = await admin.rpc("cancel_order", {
    p_order_id: orderId,
    p_staff_id: staffId,
    p_reason: reason,
  });
  if (error) throw operationError(error, "주문 취소 중 오류가 발생했습니다.");
  const result = (data as { order_id: string; was_cancelled: boolean }[] | null)?.[0];
  if (!result) throw new OrderOperationError(500, "주문 취소 결과를 확인하지 못했습니다.");
  return { orderId: result.order_id, wasCancelled: result.was_cancelled };
}

export async function cancelOrderItems(input: CancelOrderItemsInput, staffId: string) {
  const admin = createAdminClient();
  const args = {
    p_table_session_id: input.tableSessionId,
    p_staff_id: staffId,
    p_items: input.items.map((item) => ({ orderItemId: item.orderItemId, quantity: item.quantity })),
    p_reason_code: input.reasonCode,
    p_reason_detail: input.reasonDetail,
    p_idempotency_key: input.idempotencyKey,
  };
  const { data, error } = await retryIdempotentRpc(() => admin.rpc("cancel_order_items", args));
  if (error) throw operationError(error, "메뉴 취소 중 오류가 발생했습니다.");
  const result = (data as {
    cancellation_batch_id: string;
    cancelled_line_count: number;
    cancelled_total_quantity: number;
    was_created: boolean;
  }[] | null)?.[0];
  if (!result) throw new OrderOperationError(500, "메뉴 취소 결과를 확인하지 못했습니다.");
  return {
    cancellationBatchId: result.cancellation_batch_id,
    cancelledLineCount: result.cancelled_line_count,
    cancelledTotalQuantity: result.cancelled_total_quantity,
    wasCreated: result.was_created,
  };
}

export async function recordFulfillment(input: FulfillmentInput, staffId: string) {
  const admin = createAdminClient();
  const args = {
    p_order_item_id: input.orderItemId,
    p_component_menu_item_id: input.componentMenuItemId,
    p_quantity: input.quantity,
    p_staff_id: staffId,
    p_idempotency_key: input.idempotencyKey,
  };
  const { data, error } = await retryIdempotentRpc(() =>
    admin.rpc("record_fulfillment_with_coins", args),
  );
  if (error) throw operationError(error, "제공 상태 저장 중 오류가 발생했습니다.");
  const result = (
    data as
      | {
          fulfillment_id: string;
          fulfilled_quantity: number;
          required_quantity: number;
          was_recorded: boolean;
        }[]
      | null
  )?.[0];
  if (!result) throw new OrderOperationError(500, "제공 처리 결과를 확인하지 못했습니다.");
  return {
    fulfillmentId: result.fulfillment_id,
    fulfilledQuantity: result.fulfilled_quantity,
    requiredQuantity: result.required_quantity,
    wasRecorded: result.was_recorded,
  };
}
