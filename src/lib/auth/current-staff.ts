import "server-only";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export type CurrentStaff = {
  authUserId: string;
  staffId: string;
  displayName: string;
  expiresAt: string;
};

type StaffSessionRow = {
  staff_id: string;
  expires_at: string;
  staff: { display_name: string } | { display_name: string }[] | null;
};

export async function getCurrentStaff(): Promise<CurrentStaff | null> {
  const supabase = await createServerSupabaseClient();
  const { data: userData, error: userError } = await supabase.auth.getUser();

  if (userError || !userData.user?.is_anonymous) return null;

  const { data, error } = await supabase
    .from("staff_sessions")
    .select("staff_id, expires_at, staff:staff_id(display_name)")
    .eq("auth_user_id", userData.user.id)
    .maybeSingle();

  if (error || !data) return null;

  const row = data as StaffSessionRow;
  const staff = Array.isArray(row.staff) ? row.staff[0] : row.staff;
  if (!staff || new Date(row.expires_at).getTime() <= Date.now()) return null;

  return {
    authUserId: userData.user.id,
    staffId: row.staff_id,
    displayName: staff.display_name,
    expiresAt: row.expires_at,
  };
}
