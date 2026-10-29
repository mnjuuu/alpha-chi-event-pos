import "server-only";
import { createAdminClient } from "@/lib/supabase/admin";
import {
  startGeneralTableSession,
  type ActiveTableSession,
  type StartTableSessionRepository,
} from "./start-session";

type SessionRow = { id: string; status: "OPEN" | "CHECKOUT_PENDING" };

function createRepository(): StartTableSessionRepository {
  const admin = createAdminClient();

  return {
    async findTable(tableId) {
      const { data, error } = await admin
        .from("physical_tables")
        .select("id, is_active, kind")
        .eq("id", tableId)
        .maybeSingle();
      if (error) throw new Error(`Failed to read physical table: ${error.message}`);
      if (!data) return null;
      return { id: data.id, isActive: data.is_active, kind: data.kind };
    },

    async findActiveSession(tableId): Promise<ActiveTableSession | null> {
      const { data, error } = await admin
        .from("table_sessions")
        .select("id, status")
        .eq("physical_table_id", tableId)
        .in("status", ["OPEN", "CHECKOUT_PENDING"])
        .maybeSingle();
      if (error) throw new Error(`Failed to read active table session: ${error.message}`);
      return data ? (data as SessionRow) : null;
    },

    async createSession(tableId, staffId) {
      const { data, error } = await admin
        .from("table_sessions")
        .insert({ physical_table_id: tableId, opened_by_staff_id: staffId, status: "OPEN" })
        .select("id, status")
        .single();

      if (error?.code === "23505") return { session: null, conflict: true as const };
      if (error) throw new Error(`Failed to create table session: ${error.message}`);
      return { session: data as SessionRow, conflict: false as const };
    },
  };
}

export async function startTableSession(tableId: string, staffId: string) {
  return startGeneralTableSession(createRepository(), tableId, staffId);
}
