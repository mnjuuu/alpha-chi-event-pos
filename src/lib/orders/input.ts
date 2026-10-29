import { parseSetMenuOptions, type SetMenuOptions } from "./options";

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
    if (seen.has(rawItem.menuItemId)) return null;
    const options = parseSetMenuOptions(rawItem.options);
    if (options === null) return null;
    seen.add(rawItem.menuItemId);
    items.push({ menuItemId: rawItem.menuItemId, quantity: Number(rawItem.quantity), ...(options ? { options } : {}) });
  }

  return { tableSessionId: value.tableSessionId, items, notes, idempotencyKey: value.idempotencyKey };
}

export function parseCancellationReason(value: unknown): string | null {
  if (!isObject(value) || typeof value.reason !== "string") return null;
  const reason = value.reason.trim();
  return reason.length >= 2 && reason.length <= 200 ? reason : null;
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
