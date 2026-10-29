import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export type MeetingStatus = "CONFIRMED" | "MENU_CONFIRMED" | "KITCHEN_NOTIFIED" | "SETUP_COMPLETE" | "SEATED" | "CLOSED" | "CANCELLED";

export type MeetingReservation = {
  id: string;
  tableId: string;
  tableCode: string;
  startsAt: string;
  guestDisplayName: string;
  partySize: number;
  depositAmount: number;
  depositConfirmed: boolean;
  status: MeetingStatus;
  activeSessionId: string | null;
  items: { role: "SOUP" | "MAIN" | "SIDE"; name: string; referencePrice: number }[];
};

export type MeetingDashboardData = {
  tables: { id: string; code: string }[];
  foodMenus: { id: string; name: string }[];
  reservations: MeetingReservation[];
};

export async function getMeetingDashboardData(): Promise<MeetingDashboardData> {
  const supabase = await createServerSupabaseClient();
  const [tables, menus, reservations] = await Promise.all([
    supabase.from("physical_tables").select("id, code").eq("kind", "MEETING").eq("is_active", true).order("code"),
    supabase.from("menu_items").select("id, name").eq("category", "FOOD").eq("is_active", true).order("name"),
    supabase.from("meeting_reservations").select(
      "id, physical_table_id, starts_at, guest_display_name, party_size, deposit_amount, deposit_confirmed, status, physical_tables(code), meeting_reservation_items(menu_role, unit_price_snapshot, menu_items(name)), table_sessions(id, status)",
    ).gte("starts_at", "2026-10-30T00:00:00+09:00").lt("starts_at", "2026-10-31T02:00:00+09:00").order("starts_at"),
  ]);
  if (tables.error) throw new Error(`Failed to load meeting tables: ${tables.error.message}`);
  if (menus.error) throw new Error(`Failed to load meeting menus: ${menus.error.message}`);
  if (reservations.error) throw new Error(`Failed to load meeting reservations: ${reservations.error.message}`);

  return {
    tables: tables.data ?? [],
    foodMenus: menus.data ?? [],
    reservations: (reservations.data ?? []).map((row) => {
      const table = Array.isArray(row.physical_tables) ? row.physical_tables[0] : row.physical_tables;
      const sessions = Array.isArray(row.table_sessions)
        ? row.table_sessions
        : row.table_sessions
          ? [row.table_sessions]
          : [];
      const active = sessions.find((session) => session.status === "OPEN" || session.status === "CHECKOUT_PENDING");
      return {
        id: row.id,
        tableId: row.physical_table_id,
        tableCode: table?.code ?? "M??",
        startsAt: row.starts_at,
        guestDisplayName: row.guest_display_name,
        partySize: row.party_size,
        depositAmount: row.deposit_amount,
        depositConfirmed: row.deposit_confirmed,
        status: row.status as MeetingStatus,
        activeSessionId: active?.id ?? null,
        items: (row.meeting_reservation_items ?? []).map((item) => {
          const menu = Array.isArray(item.menu_items) ? item.menu_items[0] : item.menu_items;
          return { role: item.menu_role, name: menu?.name ?? "메뉴", referencePrice: item.unit_price_snapshot };
        }),
      };
    }),
  };
}
