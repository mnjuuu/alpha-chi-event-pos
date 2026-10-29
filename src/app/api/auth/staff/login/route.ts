import { NextResponse } from "next/server";
import { getLoginSourceHash } from "@/lib/auth/crypto";
import {
  clearLoginFailures,
  getLoginLockStatus,
  recordLoginFailure,
} from "@/lib/auth/rate-limit";
import {
  getStaffCodeLookup,
  parseStaffLoginInput,
  staffSessionExpiry,
  verifyStaffCredentials,
} from "@/lib/auth/staff-login";
import { getServerEnv } from "@/lib/env/server";
import { createAdminClient } from "@/lib/supabase/admin";
import { createServerSupabaseClient } from "@/lib/supabase/server";

export const runtime = "nodejs";

const INVALID_CREDENTIALS = "접근코드 또는 개인 코드가 올바르지 않습니다.";

function lockResponse(lockedUntil: string | null) {
  const retryAfterSeconds = lockedUntil
    ? Math.max(1, Math.ceil((new Date(lockedUntil).getTime() - Date.now()) / 1000))
    : 15 * 60;

  return NextResponse.json(
    {
      error: "로그인 시도 횟수를 초과했습니다. 잠시 후 다시 시도해 주세요.",
      retryAfterSeconds,
    },
    {
      status: 429,
      headers: { "Retry-After": String(retryAfterSeconds) },
    },
  );
}

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "요청 형식이 올바르지 않습니다." }, { status: 400 });
  }

  const input = parseStaffLoginInput(body);
  if (!input) {
    return NextResponse.json({ error: "입력값을 확인해 주세요." }, { status: 400 });
  }

  try {
    const env = getServerEnv();
    const admin = createAdminClient();
    const subjectHash = getStaffCodeLookup(input.personalCode);
    const sourceHash = getLoginSourceHash(request.headers, env.loginRateLimitPepper);

    const currentLock = await getLoginLockStatus(admin, subjectHash, sourceHash);
    if (currentLock.isLocked) return lockResponse(currentLock.lockedUntil);

    const { data: staff, error: staffError } = await admin
      .from("staff")
      .select("id, display_name, code_hash, is_active")
      .eq("code_lookup", subjectHash)
      .maybeSingle();

    if (staffError) {
      return NextResponse.json({ error: "로그인 처리 중 오류가 발생했습니다." }, { status: 500 });
    }

    const credentialsValid = await verifyStaffCredentials({
      providedAccessCode: input.accessCode,
      expectedAccessCode: env.staffSharedAccessCode,
      providedPersonalCode: input.personalCode,
      storedPersonalCodeHash: staff?.code_hash,
      staffIsActive: staff?.is_active,
    });

    if (!credentialsValid || !staff) {
      const failure = await recordLoginFailure(admin, subjectHash, sourceHash);
      if (failure.isLocked) return lockResponse(failure.lockedUntil);
      return NextResponse.json({ error: INVALID_CREDENTIALS }, { status: 401 });
    }

    await clearLoginFailures(admin, subjectHash, sourceHash);

    const supabase = await createServerSupabaseClient();
    const { data: existingUserData } = await supabase.auth.getUser();
    const existingUser = existingUserData.user;

    if (existingUser?.is_anonymous) {
      const { data: existingSession } = await supabase
        .from("staff_sessions")
        .select("staff_id, expires_at")
        .eq("auth_user_id", existingUser.id)
        .maybeSingle();

      if (
        existingSession &&
        existingSession.staff_id === staff.id &&
        new Date(existingSession.expires_at).getTime() > Date.now()
      ) {
        return NextResponse.json({
          staff: { id: staff.id, displayName: staff.display_name },
          expiresAt: existingSession.expires_at,
          reusedSession: true,
        });
      }
    }

    if (existingUser) {
      await supabase.auth.signOut({ scope: "local" });
    }

    const { data: anonymousSignIn, error: anonymousError } =
      await supabase.auth.signInAnonymously();

    if (anonymousError || !anonymousSignIn.user) {
      return NextResponse.json({ error: "직원 세션을 생성하지 못했습니다." }, { status: 500 });
    }

    const expiresAt = staffSessionExpiry().toISOString();
    const { error: sessionError } = await admin.from("staff_sessions").insert({
      auth_user_id: anonymousSignIn.user.id,
      staff_id: staff.id,
      expires_at: expiresAt,
    });

    if (sessionError) {
      await supabase.auth.signOut({ scope: "local" });
      await admin.auth.admin.deleteUser(anonymousSignIn.user.id);
      return NextResponse.json({ error: "직원 세션을 저장하지 못했습니다." }, { status: 500 });
    }

    return NextResponse.json({
      staff: { id: staff.id, displayName: staff.display_name },
      expiresAt,
      reusedSession: false,
    });
  } catch {
    return NextResponse.json({ error: "로그인 서버에 연결할 수 없습니다. 잠시 후 다시 시도해 주세요." }, { status: 503 });
  }
}
