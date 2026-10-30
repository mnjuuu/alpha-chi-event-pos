import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { compareTableLabels, mapTableOverview, type TableOverview, type TableOverviewRow } from "./model";

export async function getTableOverviews(): Promise<TableOverview[]> {
  const supabase = await createServerSupabaseClient();
  const [{ data, error }, serviceResult] = await Promise.all([
    supabase.from("table_overview").select("*").order("code"),
    supabase.from("table_service_overview").select("physical_table_id, fulfillment_status"),
  ]);
  if (error) throw new Error(`Failed to load table overview: ${error.message}`);
  if (serviceResult.error) throw new Error(`Failed to load table service status: ${serviceResult.error.message}`);
  const serviceByTable = new Map(serviceResult.data.map((row) => [row.physical_table_id, row.fulfillment_status]));
  return (data as TableOverviewRow[]).map((row) => mapTableOverview(row, serviceByTable.get(row.id) as "EMPTY" | "COMPLETE" | "PENDING")).sort(compareTableLabels);
}

export async function getTableOverviewByCode(code: string): Promise<TableOverview | null> {
  const supabase = await createServerSupabaseClient();
  const [{ data, error }, serviceResult] = await Promise.all([
    supabase.from("table_overview").select("*").eq("code", code).maybeSingle(),
    supabase.from("table_service_overview").select("physical_table_id, fulfillment_status"),
  ]);

  if (error) throw new Error(`Failed to load table overview: ${error.message}`);
  if (serviceResult.error) throw new Error(`Failed to load table service status: ${serviceResult.error.message}`);
  const status = data ? serviceResult.data.find((row) => row.physical_table_id === data.id)?.fulfillment_status : "EMPTY";
  return data ? mapTableOverview(data as TableOverviewRow, status as "EMPTY" | "COMPLETE" | "PENDING") : null;
}
