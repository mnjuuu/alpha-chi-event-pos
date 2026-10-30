import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { optionSnapshotLabel, type SetMenuOptionSnapshot } from "@/lib/orders/options";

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
  /** Every order line, including cancelled ones, oldest first. */
  lines: CheckoutLine[];
  /** Active discounts, in the order they were applied. */
  discounts: { id: string; type: string; label: string; amount: number }[];
  jackpotAmount: number;
  jackpotEligibleAmount: number;
};

export type CheckoutLine = {
  orderItemId: string;
  orderedAt: string;
  name: string;
  optionLabel: string | null;
  itemType: string;
  unitPrice: number;
  quantity: number;
  cancelledQuantity: number;
  activeQuantity: number;
  lineTotal: number;
  orderCancelled: boolean;
};

const DISCOUNT_LABELS: Record<string, string> = {
  JACKPOT_777: "잭팟 777 (소주·병맥주)",
  MEMBER_PERCENT: "회원 10% 할인",
  MEMBER_DRINK_SERVICE: "회원 소주·맥주 2병 서비스",
  MANUAL_AMOUNT: "관리자 수동 할인",
};

export async function getCheckoutData(tableSessionId: string): Promise<CheckoutData> {
  const supabase = await createServerSupabaseClient();
  const [session, orders, benefits, coins, setting] = await Promise.all([
    supabase.from("table_sessions").select("version, status, physical_tables(kind), meeting_reservations(guest_display_name, deposit_amount, deposit_confirmed)").eq("id", tableSessionId).single(),
    supabase.from("orders").select("status, created_at, order_items(id, menu_name_snapshot, option_snapshot, created_at, quantity, cancelled_quantity, unit_price_snapshot, item_type, menu_items(sku))").eq("table_session_id", tableSessionId).order("created_at"),
    supabase.from("benefit_applications")
      .select("id, benefit_type, amount, applied_at, coin_reclaim_required_quantity, benefit_coin_reclaims(quantity)")
      .eq("table_session_id", tableSessionId).is("revoked_at", null).order("applied_at"),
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
  let jackpotEligibleAmount = 0;
  const lines: CheckoutLine[] = [];
  for (const order of orders.data ?? []) {
    for (const item of order.order_items ?? []) {
      const orderCancelled = order.status !== "CONFIRMED";
      const activeQuantity = orderCancelled ? 0 : item.quantity - item.cancelled_quantity;
      lines.push({
        orderItemId: item.id,
        orderedAt: item.created_at ?? order.created_at,
        name: item.menu_name_snapshot,
        optionLabel: optionSnapshotLabel((item.option_snapshot ?? {}) as SetMenuOptionSnapshot),
        itemType: item.item_type,
        unitPrice: item.unit_price_snapshot,
        quantity: item.quantity,
        cancelledQuantity: orderCancelled ? item.quantity : item.cancelled_quantity,
        activeQuantity,
        lineTotal: item.item_type === "PAID" ? item.unit_price_snapshot * activeQuantity : 0,
        orderCancelled,
      });
    }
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
      if (menu?.sku === "ALCOHOL-SOJU" || menu?.sku === "ALCOHOL-BEER") {
        liquorQuantity += quantity;
        jackpotEligibleAmount += item.unit_price_snapshot * quantity;
      }
    }
  }
  const activeBenefits = benefits.data ?? [];
  const active = activeBenefits.find((b) => b.benefit_type === "MEMBER_PERCENT" || b.benefit_type === "MEMBER_DRINK_SERVICE") ?? null;
  const jackpotAmount = activeBenefits.filter((b) => b.benefit_type === "JACKPOT_777").reduce((sum, b) => sum + b.amount, 0);
  lines.sort((a, b) => a.orderedAt.localeCompare(b.orderedAt));
  const table = Array.isArray(session.data.physical_tables) ? session.data.physical_tables[0] : session.data.physical_tables;
  const meeting = Array.isArray(session.data.meeting_reservations) ? session.data.meeting_reservations[0] : session.data.meeting_reservations;
  const memberDiscountAmount = activeBenefits.filter((b) => b.benefit_type !== "JACKPOT_777").reduce((sum, item) => sum + item.amount, 0);
  return {
    tableKind: table?.kind === "MEETING" ? "MEETING" : "GENERAL",
    meetingGuestName: meeting?.guest_display_name ?? null,
    meetingDepositAmount: meeting?.deposit_amount ?? 0,
    meetingDepositConfirmed: meeting?.deposit_confirmed ?? false,
    includedReferenceAmount,
    version: session.data.version,
    grossAmount,
    memberDiscountAmount,
    collectedAmount: grossAmount - memberDiscountAmount - jackpotAmount,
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
    lines,
    discounts: activeBenefits.map((b) => ({ id: b.id, type: b.benefit_type, label: DISCOUNT_LABELS[b.benefit_type] ?? b.benefit_type, amount: b.amount })),
    jackpotAmount,
    jackpotEligibleAmount,
  };
}
