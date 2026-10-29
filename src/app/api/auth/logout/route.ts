import { NextResponse } from "next/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export async function POST() {
  const supabase = await createServerSupabaseClient();
  const { data } = await supabase.auth.getUser();

  if (data.user?.is_anonymous) {
    const admin = createAdminClient();
    await admin
      .from("staff_sessions")
      .update({ revoked_at: new Date().toISOString() })
      .eq("auth_user_id", data.user.id)
      .is("revoked_at", null);
  }

  await supabase.auth.signOut({ scope: "local" });
  return NextResponse.json({ ok: true });
}
