import { describe, expect, it } from "vitest";
import { parseCreateMeetingRequest, parseMeetingDepositRequest, parseMeetingStatusRequest } from "./input";

const tableId = "10000000-0000-4000-8000-000000000006";
const menuId = "20000000-0000-4000-8000-000000000001";
const reservationId = "98000000-0000-4000-8000-000000000001";

describe("phase 6 meeting input", () => {
  it("accepts only event meeting slots", () => {
    const base = { physicalTableId: tableId, guestDisplayName: "예약팀", partySize: 8, depositAmount: 100000, depositConfirmed: true, soupMenuItemId: menuId, mainMenuItemId: menuId, sideMenuItemId: menuId, idempotencyKey: "meeting-create-1" };
    expect(parseCreateMeetingRequest({ ...base, slot: "19:00" })).not.toBeNull();
    expect(parseCreateMeetingRequest({ ...base, slot: "20:00" })).toBeNull();
  });

  it("bounds party size and deposit", () => {
    const base = { physicalTableId: tableId, slot: "21:00", guestDisplayName: "예약팀", depositConfirmed: false, soupMenuItemId: menuId, mainMenuItemId: menuId, sideMenuItemId: menuId, idempotencyKey: "meeting-create-2" };
    expect(parseCreateMeetingRequest({ ...base, partySize: 8, depositAmount: 0 })).not.toBeNull();
    expect(parseCreateMeetingRequest({ ...base, partySize: 9, depositAmount: 0 })).toBeNull();
    expect(parseCreateMeetingRequest({ ...base, partySize: 8, depositAmount: -1 })).toBeNull();
  });

  it("requires explicit deposit confirmation state", () => {
    expect(parseMeetingDepositRequest({ meetingReservationId: reservationId, depositAmount: 100000, depositConfirmed: true, idempotencyKey: "meeting-deposit-1" })).not.toBeNull();
    expect(parseMeetingDepositRequest({ meetingReservationId: reservationId, depositAmount: 100000, idempotencyKey: "meeting-deposit-1" })).toBeNull();
  });

  it("allows only ordered preparation targets", () => {
    expect(parseMeetingStatusRequest({ meetingReservationId: reservationId, targetStatus: "KITCHEN_NOTIFIED", idempotencyKey: "meeting-status-1" })).not.toBeNull();
    expect(parseMeetingStatusRequest({ meetingReservationId: reservationId, targetStatus: "SEATED", idempotencyKey: "meeting-status-1" })).toBeNull();
  });
});
