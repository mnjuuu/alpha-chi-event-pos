import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";

export type LoginLockStatus = {
  isLocked: boolean;
  failureCount: number;
  lockedUntil: string | null;
};

type LockRow = {
  is_locked: boolean;
  failure_count: number;
  locked_until: string | null;
};

function normalizeLockRow(row: LockRow | undefined): LoginLockStatus {
  return {
    isLocked: row?.is_locked ?? false,
    failureCount: row?.failure_count ?? 0,
    lockedUntil: row?.locked_until ?? null,
  };
}

export async function getLoginLockStatus(
  client: SupabaseClient,
  subjectHash: string,
  sourceHash: string,
): Promise<LoginLockStatus> {
  const { data, error } = await client.rpc("staff_login_lock_status", {
    p_subject_hash: subjectHash,
    p_source_hash: sourceHash,
  });

  if (error) throw error;
  return normalizeLockRow((data as LockRow[] | null)?.[0]);
}

export async function recordLoginFailure(
  client: SupabaseClient,
  subjectHash: string,
  sourceHash: string,
): Promise<LoginLockStatus> {
  const { data, error } = await client.rpc("record_staff_login_failure", {
    p_subject_hash: subjectHash,
    p_source_hash: sourceHash,
  });

  if (error) throw error;
  return normalizeLockRow((data as LockRow[] | null)?.[0]);
}

export async function clearLoginFailures(
  client: SupabaseClient,
  subjectHash: string,
  sourceHash: string,
): Promise<void> {
  const { error } = await client.rpc("clear_staff_login_failures", {
    p_subject_hash: subjectHash,
    p_source_hash: sourceHash,
  });

  if (error) throw error;
}
