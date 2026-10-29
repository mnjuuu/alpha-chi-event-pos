import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export type ExpenseEntry = {
  id: string; description: string; amount: number; incurredAt: string; createdAt: string;
  entryKind: "ORIGINAL" | "CORRECTION" | "CANCELLATION"; correctsExpenseId: string | null;
  reason: string | null; isEffective: boolean;
};
export type AdminSetting = { key: string; value: unknown; status: "CONFIRMED" | "UNCONFIRMED"; updatedAt: string };
export type ExpenseSettingsOverview = { generatedAt: string; effectiveExpenseAmount: number; expenses: ExpenseEntry[]; settings: AdminSetting[] };

function mapOverview(value: unknown): ExpenseSettingsOverview {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new Error("Invalid expense overview");
  const root = value as Record<string, unknown>;
  if (typeof root.generatedAt !== "string" || !Number.isSafeInteger(root.effectiveExpenseAmount)
    || !Array.isArray(root.expenses) || !Array.isArray(root.settings)) throw new Error("Invalid expense overview");
  return root as ExpenseSettingsOverview;
}

export async function getExpenseSettingsOverview(): Promise<ExpenseSettingsOverview | null> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_expense_settings_overview");
  if (error) { if (error.code === "42501") return null; throw new Error(`Failed to load expenses: ${error.message}`); }
  return mapOverview(data);
}

async function mutation(name: string, args: Record<string, unknown>) {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return (data as Array<Record<string, unknown>> | null)?.[0] ?? null;
}

export const recordExpense = (input: { description: string; amount: number; incurredAt: string; idempotencyKey: string }) =>
  mutation("admin_record_expense", { p_description: input.description, p_amount: input.amount, p_incurred_at: input.incurredAt, p_idempotency_key: input.idempotencyKey });
export const correctExpense = (input: { expenseId: string; newAmount: number | null; reason: string; idempotencyKey: string }) =>
  mutation("admin_correct_expense", { p_expense_id: input.expenseId, p_new_amount: input.newAmount, p_reason: input.reason, p_idempotency_key: input.idempotencyKey });
