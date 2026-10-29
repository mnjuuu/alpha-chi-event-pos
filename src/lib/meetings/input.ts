const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const SLOTS = ["19:00", "21:00", "23:00"] as const;

function object(value: unknown): value is Record<string, unknown> {
  return Boolean(value) && typeof value === "object" && !Array.isArray(value);
}

function uuid(value: unknown): value is string {
  return typeof value === "string" && UUID_PATTERN.test(value);
}

function key(value: unknown): value is string {
  return typeof value === "string" && value.length >= 8 && value.length <= 200;
}

export type MeetingSlot = (typeof SLOTS)[number];

export function parseCreateMeetingRequest(value: unknown) {
  if (!object(value) || !uuid(value.physicalTableId) || !key(value.idempotencyKey)) return null;
  if (typeof value.slot !== "string" || !SLOTS.includes(value.slot as MeetingSlot)) return null;
  if (typeof value.guestDisplayName !== "string") return null;
  const guestDisplayName = value.guestDisplayName.trim();
  if (guestDisplayName.length < 1 || guestDisplayName.length > 100) return null;
  if (!Number.isInteger(value.partySize) || Number(value.partySize) < 1 || Number(value.partySize) > 8) return null;
  if (!Number.isInteger(value.depositAmount) || Number(value.depositAmount) < 0) return null;
  if (typeof value.depositConfirmed !== "boolean") return null;
  if (!uuid(value.soupMenuItemId) || !uuid(value.mainMenuItemId) || !uuid(value.sideMenuItemId)) return null;
  return {
    physicalTableId: value.physicalTableId,
    slot: value.slot as MeetingSlot,
    guestDisplayName,
    partySize: Number(value.partySize),
    depositAmount: Number(value.depositAmount),
    depositConfirmed: value.depositConfirmed,
    soupMenuItemId: value.soupMenuItemId,
    mainMenuItemId: value.mainMenuItemId,
    sideMenuItemId: value.sideMenuItemId,
    idempotencyKey: value.idempotencyKey,
  };
}

export function parseMeetingDepositRequest(value: unknown) {
  if (!object(value) || !uuid(value.meetingReservationId) || !key(value.idempotencyKey)) return null;
  if (!Number.isInteger(value.depositAmount) || Number(value.depositAmount) < 0) return null;
  if (typeof value.depositConfirmed !== "boolean") return null;
  return {
    meetingReservationId: value.meetingReservationId,
    depositAmount: Number(value.depositAmount),
    depositConfirmed: value.depositConfirmed,
    idempotencyKey: value.idempotencyKey,
  };
}

export function parseMeetingStatusRequest(value: unknown) {
  if (!object(value) || !uuid(value.meetingReservationId) || !key(value.idempotencyKey)) return null;
  if (value.targetStatus !== "KITCHEN_NOTIFIED" && value.targetStatus !== "SETUP_COMPLETE") return null;
  const targetStatus = value.targetStatus as "KITCHEN_NOTIFIED" | "SETUP_COMPLETE";
  return {
    meetingReservationId: value.meetingReservationId,
    targetStatus,
    idempotencyKey: value.idempotencyKey,
  };
}

export function parseMeetingActionRequest(value: unknown) {
  return object(value) && uuid(value.meetingReservationId) && key(value.idempotencyKey)
    ? { meetingReservationId: value.meetingReservationId, idempotencyKey: value.idempotencyKey }
    : null;
}
