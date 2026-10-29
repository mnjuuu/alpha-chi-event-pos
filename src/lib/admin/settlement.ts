import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { mapAdminSettlementOverview, type AdminSettlementOverview } from "./settlement-model";
import { getExpenseSettingsOverview } from "./expenses";

export async function getAdminSettlementOverview(): Promise<AdminSettlementOverview | null> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_settlement_overview");
  if (error) {
    if (error.code === "42501") return null;
    throw new Error(`Failed to load administrator settlement: ${error.message}`);
  }
  const overview = mapAdminSettlementOverview(data);
  const expenses = await getExpenseSettingsOverview();
  return expenses ? { ...overview, recordedExpenses: { amount: expenses.effectiveExpenseAmount, includedInFinalSettlement: false } } : overview;
}
