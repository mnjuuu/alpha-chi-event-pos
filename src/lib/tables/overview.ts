import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import { mapTableOverview, type TableOverview, type TableOverviewRow } from "./model";

export async function getTableOverviews(): Promise<TableOverview[]> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.from("table_overview").select("*").order("code");
  if (error) throw new Error(`Failed to load table overview: ${error.message}`);
  return (data as TableOverviewRow[]).map(mapTableOverview);
}

export async function getTableOverviewByCode(code: string): Promise<TableOverview | null> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase
    .from("table_overview")
    .select("*")
    .eq("code", code)
    .maybeSingle();

  if (error) throw new Error(`Failed to load table overview: ${error.message}`);
  return data ? mapTableOverview(data as TableOverviewRow) : null;
}
