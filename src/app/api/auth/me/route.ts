import { NextResponse } from "next/server";
import { getCurrentAdmin } from "@/lib/auth/current-admin";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export async function GET() {
  const supabase = await createServerSupabaseClient();
  const { data: userData } = await supabase.auth.getUser();

  if (!userData.user) {
    return NextResponse.json({ authenticated: false }, { status: 401 });
  }

  if (!userData.user.is_anonymous) {
    const admin = await getCurrentAdmin();
    if (!admin) return NextResponse.json({ authenticated: false }, { status: 403 });

    return NextResponse.json({ authenticated: true, kind: "admin", admin });
  }

  const { data: session } = await supabase
    .from("staff_sessions")
    .select("expires_at, staff:staff_id(id, display_name)")
    .eq("auth_user_id", userData.user.id)
    .maybeSingle();

  if (!session) {
    return NextResponse.json({ authenticated: false }, { status: 403 });
  }

  return NextResponse.json({
    authenticated: true,
    kind: "staff",
    staff: session.staff,
    expiresAt: session.expires_at,
  });
}
