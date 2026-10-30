import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import type { CoinTransactionRecord, ItemFulfillment, MenuItem, MenuSetComponent, OrderItem, OrderItemCancellationRecord, OrderRecord } from "./model";
import type { SetMenuOptionSnapshot } from "./options";

type MenuRow = {
  id: string;
  sku: string;
  name: string;
  category: MenuItem["category"];
  price: number;
  coin_earn_per_unit: number;
  coin_redeem_cost: number | null;
};

type ComponentRow = {
  set_menu_item_id: string;
  component_menu_item_id: string;
  quantity: number;
};

type FulfillmentRow = {
  id: string;
  component_menu_item_id: string | null;
  quantity: number;
  fulfilled_at: string;
};

type OrderItemRow = {
  id: string;
  menu_item_id: string;
  menu_name_snapshot: string;
  unit_price_snapshot: number;
  quantity: number;
  cancelled_quantity: number;
  item_type: OrderItem["itemType"];
  coin_earn_per_unit_snapshot: number;
  option_snapshot: Record<string, unknown>;
  order_item_fulfillments: FulfillmentRow[] | null;
};

type OrderRow = {
  id: string;
  status: OrderRecord["status"];
  notes: string | null;
  created_at: string;
  cancelled_at: string | null;
  cancellation_reason: string | null;
  order_items: OrderItemRow[] | null;
};

export type OrderWorkspaceData = {
  menuItems: MenuItem[];
  orders: OrderRecord[];
  cancellations: OrderItemCancellationRecord[];
  coinBalance: number;
  coinTransactions: CoinTransactionRecord[];
};

export async function getOrderWorkspaceData(tableSessionId: string): Promise<OrderWorkspaceData> {
  const supabase = await createServerSupabaseClient();
  const [menuResult, componentResult, orderResult, coinResult, cancellationResult] = await Promise.all([
    supabase
      .from("menu_items")
      .select("id, sku, name, category, price, coin_earn_per_unit, coin_redeem_cost")
      .eq("is_active", true)
      .order("category")
      .order("sku"),
    supabase
      .from("menu_set_components")
      .select("set_menu_item_id, component_menu_item_id, quantity")
      .order("set_menu_item_id")
      .order("component_menu_item_id"),
    supabase
      .from("orders")
      .select(
        "id, status, notes, created_at, cancelled_at, cancellation_reason, order_items(id, menu_item_id, menu_name_snapshot, unit_price_snapshot, quantity, cancelled_quantity, item_type, coin_earn_per_unit_snapshot, option_snapshot, order_item_fulfillments(id, component_menu_item_id, quantity, fulfilled_at))",
      )
      .eq("table_session_id", tableSessionId)
      .order("created_at", { ascending: false }),
    supabase.from("coin_transactions")
      .select("id, delta, order_item_id, item_quantity, transaction_type, reason, created_at, created_by:staff!coin_transactions_created_by_staff_id_fkey(display_name)")
      .eq("table_session_id", tableSessionId)
      .order("created_at", { ascending: false }),
    supabase
      .from("order_item_cancellation_batches")
      .select("id, reason_code, reason_detail, created_at, cancelled_by:staff!order_item_cancellation_batches_cancelled_by_staff_id_fkey(display_name), order_item_cancellations(order_item_id, quantity)")
      .eq("table_session_id", tableSessionId)
      .order("created_at", { ascending: false }),
  ]);

  if (menuResult.error) throw new Error(`Failed to load menu: ${menuResult.error.message}`);
  if (componentResult.error) throw new Error(`Failed to load set components: ${componentResult.error.message}`);
  if (orderResult.error) throw new Error(`Failed to load orders: ${orderResult.error.message}`);
  if (coinResult.error) throw new Error(`Failed to load coins: ${coinResult.error.message}`);
  if (cancellationResult.error) throw new Error(`Failed to load item cancellations: ${cancellationResult.error.message}`);

  const menuRows = menuResult.data as MenuRow[];
  const menuNameById = new Map(menuRows.map((menu) => [menu.id, menu.name]));
  const componentsBySet = new Map<string, MenuSetComponent[]>();

  for (const component of componentResult.data as ComponentRow[]) {
    const list = componentsBySet.get(component.set_menu_item_id) ?? [];
    list.push({
      menuItemId: component.component_menu_item_id,
      name: menuNameById.get(component.component_menu_item_id) ?? "구성 메뉴",
      quantity: component.quantity,
    });
    componentsBySet.set(component.set_menu_item_id, list);
  }

  const menuItems: MenuItem[] = menuRows.map((menu) => ({
    id: menu.id,
    sku: menu.sku,
    name: menu.name,
    category: menu.category,
    price: menu.price,
    coinEarnPerUnit: menu.coin_earn_per_unit,
    coinRedeemCost: menu.coin_redeem_cost,
    components: componentsBySet.get(menu.id) ?? [],
  }));

  const orders: OrderRecord[] = (orderResult.data as OrderRow[]).map((order) => ({
    id: order.id,
    status: order.status,
    notes: order.notes,
    createdAt: order.created_at,
    cancelledAt: order.cancelled_at,
    cancellationReason: order.cancellation_reason,
    items: (order.order_items ?? []).map((item) => ({
      id: item.id,
      menuItemId: item.menu_item_id,
      name: item.menu_name_snapshot,
      unitPrice: item.unit_price_snapshot,
      quantity: item.quantity,
      cancelledQuantity: item.cancelled_quantity,
      itemType: item.item_type,
      coinEarnPerUnit: item.coin_earn_per_unit_snapshot,
      optionSnapshot: item.option_snapshot as SetMenuOptionSnapshot,
      issuedCoinQuantity: (coinResult.data ?? [])
        .filter((entry) => entry.order_item_id === item.id && (entry.transaction_type === "EARN" || entry.transaction_type === "CORRECTION"))
        .reduce((sum, entry) => sum + (entry.transaction_type === "EARN" ? 1 : -1) * (entry.item_quantity ?? 0), 0),
      fulfillments: (item.order_item_fulfillments ?? []).map(
        (entry): ItemFulfillment => ({
          id: entry.id,
          componentMenuItemId: entry.component_menu_item_id,
          quantity: entry.quantity,
          fulfilledAt: entry.fulfilled_at,
        }),
      ),
    })),
  }));

  const cancellations: OrderItemCancellationRecord[] = (cancellationResult.data ?? []).map((batch) => {
    const actor = Array.isArray(batch.cancelled_by) ? batch.cancelled_by[0] : batch.cancelled_by;
    return {
      id: batch.id,
      reasonCode: batch.reason_code,
      reasonDetail: batch.reason_detail,
      cancelledBy: actor?.display_name ?? "직원",
      createdAt: batch.created_at,
      items: (batch.order_item_cancellations ?? []).map((item) => ({
        orderItemId: item.order_item_id,
        quantity: item.quantity,
      })),
    };
  });

  const coinTransactions: CoinTransactionRecord[] = (coinResult.data ?? []).map((entry) => {
    const actor = Array.isArray(entry.created_by) ? entry.created_by[0] : entry.created_by;
    return {
      id: entry.id,
      transactionType: entry.transaction_type,
      orderItemId: entry.order_item_id,
      delta: entry.delta,
      itemQuantity: entry.item_quantity,
      reason: entry.reason,
      createdAt: entry.created_at,
      staffName: actor?.display_name ?? "직원",
    };
  });

  return {
    menuItems,
    orders,
    cancellations,
    coinBalance: (coinResult.data ?? []).reduce((sum, entry) => sum + entry.delta, 0),
    coinTransactions,
  };
}
