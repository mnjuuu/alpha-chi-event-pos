import bcrypt from "bcryptjs";
import { safeEqual, sha256 } from "@/lib/auth/crypto";

export const STAFF_SESSION_HOURS = 8;
export const STAFF_CODE_PATTERN = /^\d{3}$/;

const DUMMY_BCRYPT_HASH =
  "$2b$10$rkP1yyPKhNt9rvOVxGHcruBeNH4J/n8wx0.JTb1Isr6kcSSw1ZbQi";

export type StaffLoginInput = {
  accessCode: string;
  personalCode: string;
};

export function parseStaffLoginInput(value: unknown): StaffLoginInput | null {
  if (!value || typeof value !== "object") return null;

  const candidate = value as Record<string, unknown>;
  if (
    typeof candidate.accessCode !== "string" ||
    typeof candidate.personalCode !== "string" ||
    !STAFF_CODE_PATTERN.test(candidate.personalCode) ||
    candidate.accessCode.length < 1 ||
    candidate.accessCode.length > 100
  ) {
    return null;
  }

  return {
    accessCode: candidate.accessCode,
    personalCode: candidate.personalCode,
  };
}

export function getStaffCodeLookup(personalCode: string): string {
  return sha256(personalCode);
}

export async function verifyStaffCredentials(params: {
  providedAccessCode: string;
  expectedAccessCode: string;
  providedPersonalCode: string;
  storedPersonalCodeHash?: string;
  staffIsActive?: boolean;
}): Promise<boolean> {
  const personalCodeMatches = await bcrypt.compare(
    params.providedPersonalCode,
    params.storedPersonalCodeHash ?? DUMMY_BCRYPT_HASH,
  );

  return Boolean(
    params.staffIsActive &&
      params.storedPersonalCodeHash &&
      personalCodeMatches &&
      safeEqual(params.providedAccessCode, params.expectedAccessCode),
  );
}

export function staffSessionExpiry(now = new Date()): Date {
  return new Date(now.getTime() + STAFF_SESSION_HOURS * 60 * 60 * 1000);
}
