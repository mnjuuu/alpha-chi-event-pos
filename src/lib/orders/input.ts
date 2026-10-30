import { cartLineKey, parseSetMenuOptions, type SetMenuOptions } from "./options";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export type PlaceOrderInput = {
  tableSessionId: string;
  items: { menuItemId: string; quantity: number; options?: SetMenuOptions }[];
  notes: string | null;
  idempotencyKey: string;
};

export type FulfillmentInput = {
  orderItemId: string;
  componentMenuItemId: string | null;
  quantity: number;
  idempotencyKey: string;
};

export const CANCELLATION_REASON_CODES = [
  "WRONG_MENU",
  "ACCIDENTAL_ADD",
  "DUPLICATE_ORDER",
  "CUSTOMER_REQUEST",
  "SOLD_OUT",
  "OTHER",
] as const;

export type CancellationReasonCode = (typeof CANCELLATION_REASON_CODES)[number];

export type CancelOrderItemsInput = {
  tableSessionId: string;
  items: { orderItemId: string; quantity: number }[];
  reasonCode: CancellationReasonCode;
  reasonDetail: string | null;
  idempotencyKey: string;
};

export function toPlaceOrderRpcItems(items: PlaceOrderInput["items"]) {
  return items.map((item) => ({
    menu_item_id: item.menuItemId,
    quantity: item.quantity,
    ...(item.options ? { options: item.options } : {}),
  }));
}

function isObject(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}
function isIdempotencyKey(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8 && value.length <= 200;
}

export function isUuid(value: unknown): value is string {
  return typeof value === "string" && UUID_PATTERN.test(value);
}

export function parsePlaceOrderInput(value: unknown): PlaceOrderInput | null {
  if (!isObject(value) || !isUuid(value.tableSessionId) || !isIdempotencyKey(value.idempotencyKey)) {
    return null;
  }
  if (!Array.isArray(value.items) || value.items.length < 1 || value.items.length > 50) return null;
  if (value.notes !== null && value.notes !== undefined && typeof value.notes !== "string") return null;
  const notes = typeof value.notes === "string" ? value.notes : null;
  if (notes && notes.length > 500) return null;

  const seen = new Set<string>();
  const items: PlaceOrderInput["items"] = [];
  for (const rawItem of value.items) {
    if (!isObject(rawItem) || !isUuid(rawItem.menuItemId)) return null;
    if (!Number.isInteger(rawItem.quantity) || Number(rawItem.quantity) < 1 || Number(rawItem.quantity) > 99) {
      return null;
    }
    const options = parseSetMenuOptions(rawItem.options);
    if (options === null) return null;
    // The same menu may repeat with different options; identical lines are rejected.
    const key = cartLineKey(rawItem.menuItemId, options);
    if (seen.has(key)) return null;
    seen.add(key);
    items.push({ menuItemId: rawItem.menuItemId, quantity: Number(rawItem.quantity), ...(options ? { options } : {}) });
  }

  return { tableSessionId: value.tableSessionId, items, notes, idempotencyKey: value.idempotencyKey };
}

export function parseCancellationReason(value: unknown): string | null {
  if (!isObject(value) || typeof value.reason !== "string") return null;
  const reason = value.reason.trim();
  return reason.length >= 2 && reason.length <= 200 ? reason : null;
}

export function parseCancelOrderItemsInput(value: unknown): CancelOrderItemsInput | null {
  if (!isObject(value) || !isUuid(value.tableSessionId) || !isIdempotencyKey(value.idempotencyKey)) return null;
  if (!CANCELLATION_REASON_CODES.includes(value.reasonCode as CancellationReasonCode)) return null;
  if (!Array.isArray(value.items) || value.items.length < 1 || value.items.length > 50) return null;

  const items: CancelOrderItemsInput["items"] = [];
  const seen = new Set<string>();
  for (const item of value.items) {
    if (!isObject(item) || !isUuid(item.orderItemId) || !Number.isInteger(item.quantity)) return null;
    const quantity = Number(item.quantity);
    if (quantity < 1 || quantity > 99 || seen.has(item.orderItemId)) return null;
    seen.add(item.orderItemId);
    items.push({ orderItemId: item.orderItemId, quantity });
  }

  if (value.reasonDetail !== null && value.reasonDetail !== undefined && typeof value.reasonDetail !== "string") return null;
  const reasonDetail = typeof value.reasonDetail === "string" ? value.reasonDetail.trim() : null;
  if (reasonDetail && (reasonDetail.length < 2 || reasonDetail.length > 200)) return null;
  if (value.reasonCode === "OTHER" && !reasonDetail) return null;

  return {
    tableSessionId: value.tableSessionId,
    items,
    reasonCode: value.reasonCode as CancellationReasonCode,
    reasonDetail: reasonDetail || null,
    idempotencyKey: value.idempotencyKey,
  };
}

export function parseFulfillmentInput(value: unknown): FulfillmentInput | null {
  if (!isObject(value) || !isUuid(value.orderItemId) || !isIdempotencyKey(value.idempotencyKey)) {
    return null;
  }
  if (value.componentMenuItemId !== null && !isUuid(value.componentMenuItemId)) return null;
  if (!Number.isInteger(value.quantity) || Number(value.quantity) < 1 || Number(value.quantity) > 99) {
    return null;
  }

  return {
    orderItemId: value.orderItemId,
    componentMenuItemId: value.componentMenuItemId,
    quantity: Number(value.quantity),
    idempotencyKey: value.idempotencyKey,
  };
}
