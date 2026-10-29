import { createHash, timingSafeEqual } from "node:crypto";

export function sha256(value: string): string {
  return createHash("sha256").update(value, "utf8").digest("hex");
}

export function safeEqual(left: string, right: string): boolean {
  const leftHash = Buffer.from(sha256(left), "hex");
  const rightHash = Buffer.from(sha256(right), "hex");
  return timingSafeEqual(leftHash, rightHash);
}

export function getLoginSourceHash(headers: Headers, pepper: string): string {
  const forwardedFor = headers.get("x-forwarded-for")?.split(",")[0]?.trim();
  const ip = headers.get("x-real-ip") ?? forwardedFor ?? "unknown";
  const userAgent = (headers.get("user-agent") ?? "unknown").slice(0, 256);
  return sha256(`${pepper}:${ip}:${userAgent}`);
}
