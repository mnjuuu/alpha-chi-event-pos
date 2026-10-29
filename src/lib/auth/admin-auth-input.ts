export type AdminLoginInput = {
  email: string;
  password: string;
};

export function parseAdminLoginInput(value: unknown): AdminLoginInput | null {
  if (!value || typeof value !== "object") return null;

  const input = value as Record<string, unknown>;
  if (typeof input.email !== "string" || typeof input.password !== "string") return null;

  const email = input.email.trim().toLowerCase();
  if (
    email.length < 3 ||
    email.length > 254 ||
    !email.includes("@") ||
    input.password.length < 1 ||
    input.password.length > 1024
  ) {
    return null;
  }

  return { email, password: input.password };
}

export function parseTotpCode(value: unknown): string | null {
  if (!value || typeof value !== "object") return null;

  const code = (value as Record<string, unknown>).code;
  return typeof code === "string" && /^\d{6}$/.test(code) ? code : null;
}

export type MfaVerifyInput = {
  code: string;
  factorId: string | null;
};

export function parseMfaVerifyInput(value: unknown): MfaVerifyInput | null {
  const code = parseTotpCode(value);
  if (!code || !value || typeof value !== "object") return null;

  const factorId = (value as Record<string, unknown>).factorId;
  if (factorId !== undefined && factorId !== null) {
    if (
      typeof factorId !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
        factorId,
      )
    ) {
      return null;
    }
  }

  return { code, factorId: typeof factorId === "string" ? factorId : null };
}
