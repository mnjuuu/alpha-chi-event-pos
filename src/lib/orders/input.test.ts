import { describe, expect, it } from "vitest";
import { parseCancellationReason, parseFulfillmentInput, parsePlaceOrderInput } from "./input";

const SESSION_ID = "97000000-0000-4000-8000-000000000001";
const MENU_ID = "20000000-0000-4000-8000-000000000001";

describe("order input validation", () => {
  it("accepts a minimal valid order and ignores no server-owned fields", () => {
    expect(
      parsePlaceOrderInput({
        tableSessionId: SESSION_ID,
        items: [{ menuItemId: MENU_ID, quantity: 2 }],
        notes: "덜 맵게",
        idempotencyKey: "order-request-1",
      }),
    ).toEqual({
      tableSessionId: SESSION_ID,
      items: [{ menuItemId: MENU_ID, quantity: 2 }],
      notes: "덜 맵게",
      idempotencyKey: "order-request-1",
    });
  });

  it("rejects duplicate menu rows and invalid quantities", () => {
    expect(
      parsePlaceOrderInput({
        tableSessionId: SESSION_ID,
        items: [
          { menuItemId: MENU_ID, quantity: 1 },
          { menuItemId: MENU_ID, quantity: 2 },
        ],
        idempotencyKey: "order-request-2",
      }),
    ).toBeNull();
    expect(
      parsePlaceOrderInput({
        tableSessionId: SESSION_ID,
        items: [{ menuItemId: MENU_ID, quantity: 0 }],
        idempotencyKey: "order-request-3",
      }),
    ).toBeNull();
  });

  it("preserves valid set options and rejects malformed selections", () => {
    expect(parsePlaceOrderInput({
      tableSessionId: SESSION_ID,
      items: [{ menuItemId: MENU_ID, quantity: 1, options: { chickenFlavor: "SOY" } }],
      idempotencyKey: "order-options-1",
    })?.items[0].options).toEqual({ chickenFlavor: "SOY" });
    expect(parsePlaceOrderInput({
      tableSessionId: SESSION_ID,
      items: [{ menuItemId: MENU_ID, quantity: 1, options: { dessertType: "SORBET", dessertMenuItemId: "bad" } }],
      idempotencyKey: "order-options-2",
    })).toBeNull();
  });

  it("requires a meaningful cancellation reason", () => {
    expect(parseCancellationReason({ reason: "  손님 요청  " })).toBe("손님 요청");
    expect(parseCancellationReason({ reason: " " })).toBeNull();
  });

  it("validates fulfillment item, component, quantity and retry key", () => {
    expect(
      parseFulfillmentInput({
        orderItemId: SESSION_ID,
        componentMenuItemId: MENU_ID,
        quantity: 1,
        idempotencyKey: "fulfill-request-1",
      }),
    ).toMatchObject({ componentMenuItemId: MENU_ID, quantity: 1 });
    expect(
      parseFulfillmentInput({
        orderItemId: SESSION_ID,
        componentMenuItemId: "bad",
        quantity: 1,
        idempotencyKey: "fulfill-request-2",
      }),
    ).toBeNull();
  });
});
