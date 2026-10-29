import { describe, expect, it } from "vitest";
import { mapAdminSettlementOverview } from "./settlement-model";

const payload = {
  generatedAt: "2026-10-29T13:00:00Z",
  confirmedGeneral: {
    paymentCount: 1, grossAmount: 10000, memberPercentClubBurdenAmount: 1000,
    collectedAmount: 9000, ownerShareAmount: 5000, cashRemainderBeforeExpenses: 4000,
    ownerSharePolicy: "GROSS_BEFORE_DISCOUNT_50_PERCENT", memberPercentPolicy: "CLUB_FULL",
  },
  recordedExpenses: { amount: 500, includedInFinalSettlement: false },
  unconfirmed: {
    manualDiscountPaymentCount: 0, manualDiscountAmount: 0, coinRewardQuantity: 1,
    coinRewardReferenceAmount: 2000, meetingPaymentCount: 1,
    meetingAdditionalOrderCollectedAmount: 5000, meetingConfirmedDepositCount: 1,
    meetingConfirmedDepositAmount: 30000, meetingIncludedReferenceAmount: 12000,
  },
  finalSettlement: { available: false, reason: "UNCONFIRMED_POLICIES_REMAIN" },
};

describe("mapAdminSettlementOverview", () => {
  it("maps confirmed and unconfirmed settlement sections", () => {
    expect(mapAdminSettlementOverview(payload)).toEqual(payload);
  });
  it("rejects an unsafe numeric aggregate", () => {
    expect(() => mapAdminSettlementOverview({
      ...payload,
      confirmedGeneral: { ...payload.confirmedGeneral, grossAmount: "10000" },
    })).toThrow("confirmedGeneral.grossAmount");
  });
  it("does not accept a falsely available final settlement", () => {
    expect(() => mapAdminSettlementOverview({
      ...payload,
      finalSettlement: { available: true, reason: "UNCONFIRMED_POLICIES_REMAIN" },
    })).toThrow("finalSettlement.available");
  });
});
