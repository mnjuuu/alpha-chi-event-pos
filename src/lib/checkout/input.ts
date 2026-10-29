import { parseSetMenuOptions, type SetMenuOptions } from "@/lib/orders/options";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function object(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}
function uuid(value: unknown): value is string {
  return typeof value === "string" && UUID_PATTERN.test(value);
}

function key(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8 && value.length <= 200;
}

export function parseSessionRequest(value: unknown): { tableSessionId: string } | null {
  return object(value) && uuid(value.tableSessionId) ? { tableSessionId: value.tableSessionId } : null;
}

export function parseIdempotentSessionRequest(
  value: unknown,
): { tableSessionId: string; idempotencyKey: string } | null {
  return object(value) && uuid(value.tableSessionId) && key(value.idempotencyKey)
    ? { tableSessionId: value.tableSessionId, idempotencyKey: value.idempotencyKey }
    : null;
}

export function parseBenefitReclaimRequest(
  value: unknown,
): { benefitApplicationId: string; physicalCoinsReclaimed: true; idempotencyKey: string } | null {
  if (!object(value) || !uuid(value.benefitApplicationId) || !key(value.idempotencyKey)) return null;
  if (value.physicalCoinsReclaimed !== true) return null;
  return {
    benefitApplicationId: value.benefitApplicationId,
    physicalCoinsReclaimed: true,
    idempotencyKey: value.idempotencyKey,
  };
}
export function parseReopenRequest(value: unknown): { tableSessionId: string; reason: string } | null {
  if (!object(value) || !uuid(value.tableSessionId) || typeof value.reason !== "string") return null;
  const reason = value.reason.trim();
  return reason.length >= 2 && reason.length <= 200 ? { tableSessionId: value.tableSessionId, reason } : null;
}

export function parseCoinIssueRequest(
  value: unknown,
): { orderItemId: string; quantity: number; idempotencyKey: string } | null {
  if (!object(value) || !uuid(value.orderItemId) || !key(value.idempotencyKey)) return null;
  if (!Number.isInteger(value.quantity) || Number(value.quantity) < 1 || Number(value.quantity) > 99) return null;
  return { orderItemId: value.orderItemId, quantity: Number(value.quantity), idempotencyKey: value.idempotencyKey };
}

export function parseCoinAdjustmentRequest(
  value: unknown,
): { tableSessionId: string; delta: number; reason: string; idempotencyKey: string } | null {
  if (!object(value) || !uuid(value.tableSessionId) || !key(value.idempotencyKey)) return null;
  if (!Number.isInteger(value.delta) || Number(value.delta) === 0 || Math.abs(Number(value.delta)) > 32767) return null;
  if (typeof value.reason !== "string") return null;
  const reason = value.reason.trim();
  return reason.length >= 2 && reason.length <= 200
    ? { tableSessionId: value.tableSessionId, delta: Number(value.delta), reason, idempotencyKey: value.idempotencyKey }
    : null;
}

export function parseCoinRedemptionRequest(
  value: unknown,
): { tableSessionId: string; menuItemId: string; quantity: number; options?: SetMenuOptions; idempotencyKey: string } | null {
  if (!object(value) || !uuid(value.tableSessionId) || !uuid(value.menuItemId) || !key(value.idempotencyKey)) return null;
  if (!Number.isInteger(value.quantity) || Number(value.quantity) < 1 || Number(value.quantity) > 99) return null;
  const options = parseSetMenuOptions(value.options);
  if (options === null) return null;
  return {
    tableSessionId: value.tableSessionId,
    menuItemId: value.menuItemId,
    quantity: Number(value.quantity),
    ...(options ? { options } : {}),
    idempotencyKey: value.idempotencyKey,
  };
}

export function parsePaymentRequest(
  value: unknown,
): { tableSessionId: string; expectedVersion: number; transferConfirmed: true; idempotencyKey: string } | null {
  if (!object(value) || !uuid(value.tableSessionId) || !key(value.idempotencyKey)) return null;
  if (!Number.isInteger(value.expectedVersion) || Number(value.expectedVersion) < 1 || value.transferConfirmed !== true) return null;
  return {
    tableSessionId: value.tableSessionId,
    expectedVersion: Number(value.expectedVersion),
    transferConfirmed: true,
    idempotencyKey: value.idempotencyKey,
  };
}

export function parseMeetingPaymentRequest(
  value: unknown,
): { tableSessionId: string; expectedVersion: number; transferConfirmed: boolean; idempotencyKey: string } | null {
  if (!object(value) || !uuid(value.tableSessionId) || !key(value.idempotencyKey)) return null;
  if (!Number.isInteger(value.expectedVersion) || Number(value.expectedVersion) < 1) return null;
  if (typeof value.transferConfirmed !== "boolean") return null;
  return {
    tableSessionId: value.tableSessionId,
    expectedVersion: Number(value.expectedVersion),
    transferConfirmed: value.transferConfirmed,
    idempotencyKey: value.idempotencyKey,
  };
}
