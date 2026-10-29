import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export type CheckoutData = {
  tableKind: "GENERAL" | "MEETING";
  meetingGuestName: string | null;
  meetingDepositAmount: number;
  meetingDepositConfirmed: boolean;
  includedReferenceAmount: number;
  version: number;
  grossAmount: number;
  memberDiscountAmount: number;
  collectedAmount: number;
  coinBalance: number;
  liquorQuantity: number;
  activeBenefit: {
    id: string;
    type: string;
    amount: number;
    coinReclaimRequired: number;
    coinReclaimCompleted: number;
  } | null;
  percentPolicyConfirmed: boolean;
};

export async function getCheckoutData(tableSessionId: string): Promise<CheckoutData> {
  const supabase = await createServerSupabaseClient();
  const [session, orders, benefits, coins, setting] = await Promise.all([
    supabase.from("table_sessions").select("version, status, physical_tables(kind), meeting_reservations(guest_display_name, deposit_amount, deposit_confirmed)").eq("id", tableSessionId).single(),
    supabase.from("orders").select("status, order_items(quantity, cancelled_quantity, unit_price_snapshot, item_type, menu_items(sku))").eq("table_session_id", tableSessionId),
    supabase.from("benefit_applications")
      .select("id, benefit_type, amount, coin_reclaim_required_quantity, benefit_coin_reclaims(quantity)")
      .eq("table_session_id", tableSessionId).is("revoked_at", null),
    supabase.from("coin_transactions").select("delta").eq("table_session_id", tableSessionId),
    supabase.from("app_settings").select("status").eq("key", "member_discount_rounding").maybeSingle(),
  ]);
  for (const result of [session, orders, benefits, coins, setting]) {
    if (result.error) throw new Error(`Failed to load checkout: ${result.error.message}`);
  }
  if (!session.data || session.data.status !== "CHECKOUT_PENDING") throw new Error("Checkout session is not pending");
  let grossAmount = 0;
  let includedReferenceAmount = 0;
  let liquorQuantity = 0;
  for (const order of orders.data ?? []) {
    if (order.status !== "CONFIRMED") continue;
    for (const item of order.order_items ?? []) {
      const quantity = item.quantity - item.cancelled_quantity;
      if (item.item_type === "MEETING_INCLUDED") {
        includedReferenceAmount += item.unit_price_snapshot * quantity;
        continue;
      }
      if (item.item_type !== "PAID") continue;
      grossAmount += item.unit_price_snapshot * quantity;
      const menu = Array.isArray(item.menu_items) ? item.menu_items[0] : item.menu_items;
      if (menu?.sku === "ALCOHOL-SOJU" || menu?.sku === "ALCOHOL-BEER") liquorQuantity += quantity;
    }
  }
  const active = (benefits.data ?? [])[0] ?? null;
  const table = Array.isArray(session.data.physical_tables) ? session.data.physical_tables[0] : session.data.physical_tables;
  const meeting = Array.isArray(session.data.meeting_reservations) ? session.data.meeting_reservations[0] : session.data.meeting_reservations;
  const memberDiscountAmount = (benefits.data ?? []).reduce((sum, item) => sum + item.amount, 0);
  return {
    tableKind: table?.kind === "MEETING" ? "MEETING" : "GENERAL",
    meetingGuestName: meeting?.guest_display_name ?? null,
    meetingDepositAmount: meeting?.deposit_amount ?? 0,
    meetingDepositConfirmed: meeting?.deposit_confirmed ?? false,
    includedReferenceAmount,
    version: session.data.version,
    grossAmount,
    memberDiscountAmount,
    collectedAmount: grossAmount - memberDiscountAmount,
    coinBalance: (coins.data ?? []).reduce((sum, item) => sum + item.delta, 0),
    liquorQuantity,
    activeBenefit: active ? {
      id: active.id,
      type: active.benefit_type,
      amount: active.amount,
      coinReclaimRequired: active.coin_reclaim_required_quantity,
      coinReclaimCompleted: (active.benefit_coin_reclaims ?? []).reduce((sum, item) => sum + item.quantity, 0),
    } : null,
    percentPolicyConfirmed: setting.data?.status === "CONFIRMED",
  };
}
