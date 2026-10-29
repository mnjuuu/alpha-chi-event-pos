import { describe, expect, it } from "vitest";
import { buildFulfillmentLines, orderTotal, orderTotalLabel, type MenuItem, type OrderRecord } from "./model";

const menus: MenuItem[] = [
  {
    id: "set-a",
    sku: "SET-A",
    name: "세트 A",
    category: "SET",
    price: 21400,
    coinEarnPerUnit: 2,
    coinRedeemCost: null,
    components: [
      { menuItemId: "chicken", name: "치킨", quantity: 1 },
      { menuItemId: "fries", name: "감자튀김", quantity: 1 },
    ],
  },
  {
    id: "soju",
    sku: "ALCOHOL-SOJU",
    name: "소주",
    category: "ALCOHOL",
    price: 5000,
    coinEarnPerUnit: 1,
    coinRedeemCost: 7,
    components: [],
  },
];

const order: OrderRecord = {
  id: "order-1",
  status: "CONFIRMED",
  notes: null,
  createdAt: "2026-10-28T12:00:00Z",
  cancelledAt: null,
  cancellationReason: null,
  items: [
    {
      id: "item-set",
      menuItemId: "set-a",
      name: "세트 A",
      unitPrice: 21400,
      quantity: 1,
      cancelledQuantity: 0,
      itemType: "PAID",
      coinEarnPerUnit: 2,
      issuedCoinQuantity: 0,
      optionSnapshot: { kind: "A_CHICKEN", chickenFlavor: "SOY", chickenFlavorLabel: "간장" },
      fulfillments: [
        {
          id: "fulfillment-1",
          componentMenuItemId: "chicken",
          quantity: 1,
          fulfilledAt: "2026-10-28T12:05:00Z",
        },
      ],
    },
    {
      id: "item-soju",
      menuItemId: "soju",
      name: "소주",
      unitPrice: 5000,
      quantity: 2,
      cancelledQuantity: 0,
      itemType: "PAID",
      coinEarnPerUnit: 1,
      issuedCoinQuantity: 0,
      optionSnapshot: {},
      fulfillments: [],
    },
  ],
};

describe("order view model", () => {
  it("uses price snapshots once and excludes a cancelled order from revenue", () => {
    expect(orderTotal(order)).toBe(31400);
    expect(orderTotal({ ...order, status: "CANCELLED" })).toBe(0);
  });

  it("tracks set components independently without creating billable items", () => {
    expect(buildFulfillmentLines(order, menus)).toEqual([
      expect.objectContaining({ label: "세트 A · 치킨 (치킨 맛: 간장)", fulfilled: 1, required: 1 }),
      expect.objectContaining({ label: "세트 A · 감자튀김 (치킨 맛: 간장)", fulfilled: 0, required: 1 }),
      expect.objectContaining({ label: "소주", fulfilled: 0, required: 2 }),
    ]);
  });

  it("keeps meeting included menu reference prices out of the amount due", () => {
    const included = {
      ...order,
      items: order.items.map((item) => ({ ...item, itemType: "MEETING_INCLUDED" as const })),
    };
    expect(orderTotal(included)).toBe(0);
    expect(orderTotalLabel(included)).toBe("입장료 포함");
  });
});
