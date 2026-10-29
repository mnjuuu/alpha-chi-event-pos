import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";
import {
  mapAdminOperationalOverview,
  type AdminOperationalOverview,
} from "./overview-model";

export async function getAdminOperationalOverview(): Promise<AdminOperationalOverview | null> {
  const supabase = await createServerSupabaseClient();
  const { data, error } = await supabase.rpc("admin_operational_overview");

  if (error) {
    // A page and its parent layout can render concurrently. The protected
    // layout owns the login/MFA redirect; avoid turning an expected database
    // denial into a rendered error while that redirect is being resolved.
    if (error.code === "42501") return null;
    throw new Error(`Failed to load administrator overview: ${error.message}`);
  }

  return mapAdminOperationalOverview(data);
}
