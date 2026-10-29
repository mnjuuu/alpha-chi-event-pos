import { describe, expect, it } from "vitest";
import { mapAdminOperationalOverview } from "./overview-model";

const overview = {
  generatedAt: "2026-10-29T12:00:00Z",
  tables: {
    total: 2,
    empty: 1,
    occupied: 1,
    checkoutPending: 0,
    reserved: 0,
    unpaidGrossAmount: 10000,
    items: [
      {
        id: "table-1",
        code: "A01",
        label: "A01",
        kind: "GENERAL",
        status: "OCCUPIED",
        unpaidAmount: 10000,
        openedAt: "2026-10-29T11:00:00Z",
        nextReservationAt: null,
      },
    ],
  },
  payments: {
    completedCount: 1,
    grossAmount: 10000,
    memberDiscountAmount: 1000,
    manualDiscountAmount: 0,
    collectedAmount: 9000,
  },
  benefits: {
    memberPercentCount: 1,
    memberPercentAmount: 1000,
    memberDrinkCount: 0,
    memberDrinkAmount: 0,
    manualCount: 0,
    manualAmount: 0,
    pendingCoinReclaimQuantity: 0,
  },
  coins: {
    earned: 2,
    redeemed: 1,
    netAdjustments: 0,
    netBalance: 1,
    rewardItemQuantity: 1,
  },
  meetings: {
    activeCount: 1,
    depositConfirmedCount: 1,
    statusCounts: { MENU_CONFIRMED: 1 },
  },
  unconfirmed: {
    provisionalPaymentCount: 1,
    provisionalOwnerShareAmount: 5000,
    coinRewardReferenceAmount: 2000,
    meetingIncludedReferenceAmount: 12000,
    confirmedMeetingDepositAmount: 30000,
    unconfirmedSettingCount: 2,
  },
};

describe("mapAdminOperationalOverview", () => {
  it("maps the bounded dashboard payload", () => {
    expect(mapAdminOperationalOverview(overview)).toEqual(overview);
  });

  it("rejects an unknown table status", () => {
    expect(() =>
      mapAdminOperationalOverview({
        ...overview,
        tables: {
          ...overview.tables,
          items: [{ ...overview.tables.items[0], status: "BROKEN" }],
        },
      }),
    ).toThrow("tables.items.status");
  });

  it("rejects unsafe or stringified aggregate numbers", () => {
    expect(() =>
      mapAdminOperationalOverview({
        ...overview,
        payments: { ...overview.payments, collectedAmount: "9000" },
      }),
    ).toThrow("payments.collectedAmount");
  });
});
