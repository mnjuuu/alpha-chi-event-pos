import { formatWon } from "@/lib/tables/model";
import { optionSnapshotLabel, type SetMenuOptionSnapshot } from "./options";

export const MENU_CATEGORIES = ["ALL", "SET", "FOOD", "ALCOHOL", "DRINK"] as const;
export type MenuCategoryFilter = (typeof MENU_CATEGORIES)[number];
export type MenuCategory = Exclude<MenuCategoryFilter, "ALL">;

export const CATEGORY_LABELS: Record<MenuCategoryFilter, string> = {
  ALL: "전체",
  SET: "세트",
  FOOD: "안주",
  ALCOHOL: "주류",
  DRINK: "음료",
};

export type MenuSetComponent = {
  menuItemId: string;
  name: string;
  quantity: number;
};

export type MenuItem = {
  id: string;
  sku: string;
  name: string;
  category: MenuCategory;
  price: number;
  coinEarnPerUnit: number;
  coinRedeemCost: number | null;
  components: MenuSetComponent[];
};

export type ItemFulfillment = {
  id: string;
  componentMenuItemId: string | null;
  quantity: number;
  fulfilledAt: string;
};

export type OrderItem = {
  id: string;
  menuItemId: string;
  name: string;
  unitPrice: number;
  quantity: number;
  cancelledQuantity: number;
  itemType: "PAID" | "COIN_REWARD" | "MEETING_INCLUDED";
  coinEarnPerUnit: number;
  issuedCoinQuantity: number;
  optionSnapshot: SetMenuOptionSnapshot;
  fulfillments: ItemFulfillment[];
};

function effectiveSetComponents(item: OrderItem, menu: MenuItem): MenuSetComponent[] {
  if (menu.sku !== "SET-F" || !item.optionSnapshot.dessertMenuItemId || !item.optionSnapshot.dessertMenuName) return menu.components;
  return menu.components.map((component) => component.menuItemId === "20000000-0000-4000-8000-000000000019"
    ? { ...component, menuItemId: item.optionSnapshot.dessertMenuItemId!, name: item.optionSnapshot.dessertMenuName! }
    : component);
}

export function fulfilledItemQuantity(item: OrderItem, menu: MenuItem | undefined): number {
  if (!menu) return 0;
  if (menu.category !== "SET") {
    return item.fulfillments.filter((entry) => entry.componentMenuItemId === null)
      .reduce((sum, entry) => sum + entry.quantity, 0);
  }
  const components = effectiveSetComponents(item, menu);
  if (components.length === 0) return 0;
  return Math.min(...components.map((component) => Math.floor(
    item.fulfillments.filter((entry) => entry.componentMenuItemId === component.menuItemId)
      .reduce((sum, entry) => sum + entry.quantity, 0) / component.quantity,
  )));
}

export type OrderRecord = {
  id: string;
  status: "CONFIRMED" | "CANCELLED";
  notes: string | null;
  createdAt: string;
  cancelledAt: string | null;
  cancellationReason: string | null;
  items: OrderItem[];
};

export type OrderItemCancellationRecord = {
  id: string;
  reasonCode: string;
  reasonDetail: string | null;
  cancelledBy: string;
  createdAt: string;
  items: { orderItemId: string; quantity: number }[];
};

export type CoinTransactionRecord = {
  id: string;
  transactionType: "EARN" | "REDEEM" | "ADJUST" | "CORRECTION";
  orderItemId: string | null;
  delta: number;
  itemQuantity: number | null;
  reason: string | null;
  createdAt: string;
  staffName: string;
};

export function cancellableItemQuantity(item: OrderItem, menu: MenuItem | undefined): number {
  const activeQuantity = item.quantity - item.cancelledQuantity;
  if (!menu || activeQuantity <= 0) return 0;
  if (menu.category !== "SET") {
    return Math.max(0, activeQuantity - fulfilledItemQuantity(item, menu));
  }

  const components = effectiveSetComponents(item, menu);
  const minimumKeptQuantity = components.reduce((maximum, component) => {
    const fulfilled = item.fulfillments
      .filter((entry) => entry.componentMenuItemId === component.menuItemId)
      .reduce((sum, entry) => sum + entry.quantity, 0);
    return Math.max(maximum, Math.ceil(fulfilled / component.quantity));
  }, 0);
  return Math.max(0, activeQuantity - minimumKeptQuantity);
}

export type FulfillmentLine = {
  key: string;
  orderItemId: string;
  componentMenuItemId: string | null;
  label: string;
  fulfilled: number;
  required: number;
};

export function orderTotal(order: OrderRecord): number {
  if (order.status === "CANCELLED") return 0;
  return order.items.reduce(
    (sum, item) => item.itemType === "PAID" ? sum + item.unitPrice * (item.quantity - item.cancelledQuantity) : sum,
    0,
  );
}

export function orderTotalLabel(order: OrderRecord): string {
  if (order.status !== "CANCELLED" && order.items.some((item) => item.itemType === "MEETING_INCLUDED") && orderTotal(order) === 0) return "입장료 포함";
  return formatWon(orderTotal(order));
}

export function buildFulfillmentLines(order: OrderRecord, menuItems: MenuItem[]): FulfillmentLine[] {
  const menuById = new Map(menuItems.map((menu) => [menu.id, menu]));
  const lines: FulfillmentLine[] = [];

  for (const item of order.items) {
    const menu = menuById.get(item.menuItemId);
    if (menu?.category === "SET") {
      const components = effectiveSetComponents(item, menu);
      for (const component of components) {
        const optionLabel = optionSnapshotLabel(item.optionSnapshot);
        lines.push({
          key: `${item.id}:${component.menuItemId}`,
          orderItemId: item.id,
          componentMenuItemId: component.menuItemId,
          label: `${item.name} · ${component.name}${menu.sku === "SET-A" && optionLabel ? ` (${optionLabel})` : ""}`,
          fulfilled: item.fulfillments
            .filter((entry) => entry.componentMenuItemId === component.menuItemId)
            .reduce((sum, entry) => sum + entry.quantity, 0),
          required: (item.quantity - item.cancelledQuantity) * component.quantity,
        });
      }
      continue;
    }

    lines.push({
      key: `${item.id}:item`,
      orderItemId: item.id,
      componentMenuItemId: null,
      label: item.name,
      fulfilled: item.fulfillments
        .filter((entry) => entry.componentMenuItemId === null)
        .reduce((sum, entry) => sum + entry.quantity, 0),
      required: item.quantity - item.cancelledQuantity,
    });
  }

  return lines;
}

const dateTimeFormatter = new Intl.DateTimeFormat("ko-KR", {
  timeZone: "Asia/Seoul",
  month: "numeric",
  day: "numeric",
  hour: "2-digit",
  minute: "2-digit",
  hour12: false,
});

export function formatOrderTime(value: string): string {
  return dateTimeFormatter.format(new Date(value));
}
