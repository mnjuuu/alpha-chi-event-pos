import { describe, expect, it } from "vitest";
import { parseCancellationReason, parseCancelOrderItemsInput, parseFulfillmentInput, parsePlaceOrderInput, toPlaceOrderRpcItems } from "./input";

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

  it("accepts the same menu on separate lines when the options differ", () => {
    const parsed = parsePlaceOrderInput({
      tableSessionId: SESSION_ID,
      items: [
        { menuItemId: MENU_ID, quantity: 2, options: { chickenFlavor: "BASIC" } },
        { menuItemId: MENU_ID, quantity: 1, options: { chickenFlavor: "SOY" } },
      ],
      idempotencyKey: "order-request-options",
    });
    expect(parsed?.items).toHaveLength(2);
    expect(
      parsePlaceOrderInput({
        tableSessionId: SESSION_ID,
        items: [
          { menuItemId: MENU_ID, quantity: 1, options: { chickenFlavor: "SOY" } },
          { menuItemId: MENU_ID, quantity: 1, options: { chickenFlavor: "SOY" } },
        ],
        idempotencyKey: "order-request-options-dup",
      }),
    ).toBeNull();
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

  it("omits the options key for ordinary-menu RPC rows", () => {
    expect(toPlaceOrderRpcItems([{ menuItemId: MENU_ID, quantity: 2 }])).toEqual([
      { menu_item_id: MENU_ID, quantity: 2 },
    ]);
    expect(toPlaceOrderRpcItems([{ menuItemId: MENU_ID, quantity: 1, options: { chickenFlavor: "SOY" } }]))
      .toEqual([{ menu_item_id: MENU_ID, quantity: 1, options: { chickenFlavor: "SOY" } }]);
  });

  it("requires a meaningful cancellation reason", () => {
    expect(parseCancellationReason({ reason: "  손님 요청  " })).toBe("손님 요청");
    expect(parseCancellationReason({ reason: " " })).toBeNull();
  });

  it("validates an atomic item cancellation request and requires OTHER detail", () => {
    expect(parseCancelOrderItemsInput({
      tableSessionId: SESSION_ID,
      items: [{ orderItemId: MENU_ID, quantity: 2 }],
      reasonCode: "DUPLICATE_ORDER",
      reasonDetail: null,
      idempotencyKey: "cancel-items-1",
    })).toMatchObject({ reasonCode: "DUPLICATE_ORDER", items: [{ quantity: 2 }] });
    expect(parseCancelOrderItemsInput({
      tableSessionId: SESSION_ID,
      items: [{ orderItemId: MENU_ID, quantity: 1 }],
      reasonCode: "OTHER",
      reasonDetail: " ",
      idempotencyKey: "cancel-items-2",
    })).toBeNull();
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
