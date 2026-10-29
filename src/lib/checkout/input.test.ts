import { describe, expect, it } from "vitest";
import {
  parseCoinAdjustmentRequest,
  parseBenefitReclaimRequest,
  parseCoinRedemptionRequest,
  parsePaymentRequest,
  parseReopenRequest,
} from "./input";

const sessionId = "98000000-0000-4000-8000-000000000001";
const menuId = "20000000-0000-4000-8000-000000000031";

describe("phase 5 input validation", () => {
  it("requires a non-zero integer adjustment and a reason", () => {
    expect(parseCoinAdjustmentRequest({ tableSessionId: sessionId, delta: -2, reason: "현장 회수", idempotencyKey: "adjust-0001" }))
      .toMatchObject({ delta: -2, reason: "현장 회수" });
    expect(parseCoinAdjustmentRequest({ tableSessionId: sessionId, delta: 0, reason: "현장 회수", idempotencyKey: "adjust-0001" })).toBeNull();
    expect(parseCoinAdjustmentRequest({ tableSessionId: sessionId, delta: 1, reason: "x", idempotencyKey: "adjust-0001" })).toBeNull();
  });

  it("accepts only bounded coin redemption quantities", () => {
    expect(parseCoinRedemptionRequest({ tableSessionId: sessionId, menuItemId: menuId, quantity: 1, idempotencyKey: "redeem-0001" })).not.toBeNull();
    expect(parseCoinRedemptionRequest({ tableSessionId: sessionId, menuItemId: menuId, quantity: 0, idempotencyKey: "redeem-0001" })).toBeNull();
  });

  it("requires explicit transfer confirmation and a positive version", () => {
    expect(parsePaymentRequest({ tableSessionId: sessionId, expectedVersion: 4, transferConfirmed: true, idempotencyKey: "payment-0001" })).not.toBeNull();
    expect(parsePaymentRequest({ tableSessionId: sessionId, expectedVersion: 4, transferConfirmed: false, idempotencyKey: "payment-0001" })).toBeNull();
  });

  it("requires a meaningful checkout reopen reason", () => {
    expect(parseReopenRequest({ tableSessionId: sessionId, reason: " 추가 주문 " })).toEqual({ tableSessionId: sessionId, reason: "추가 주문" });
    expect(parseReopenRequest({ tableSessionId: sessionId, reason: "x" })).toBeNull();
  });

  it("requires an explicit physical coin reclaim attestation", () => {
    expect(parseBenefitReclaimRequest({
      benefitApplicationId: sessionId,
      physicalCoinsReclaimed: true,
      idempotencyKey: "reclaim-0001",
    })).not.toBeNull();
    expect(parseBenefitReclaimRequest({
      benefitApplicationId: sessionId,
      physicalCoinsReclaimed: false,
      idempotencyKey: "reclaim-0001",
    })).toBeNull();
  });
});
