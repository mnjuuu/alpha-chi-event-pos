import { createHash, randomUUID } from "node:crypto";
import bcrypt from "bcryptjs";
import { createClient } from "@supabase/supabase-js";

const targetUrl = process.env.LOAD_TEST_TARGET_URL ?? "http://localhost:3000";
const accessCode = process.env.LOAD_TEST_ACCESS_CODE;
const apiUrl = process.env.API_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceRoleKey = process.env.SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY;

if (!accessCode || !apiUrl || !serviceRoleKey) {
  throw new Error("LOAD_TEST_ACCESS_CODE, API_URL, and SERVICE_ROLE_KEY are required");
}

const db = createClient(apiUrl, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});
const runId = `p8-load-${Date.now()}-${randomUUID().slice(0, 8)}`;
const staffId = randomUUID();
const tableId = randomUUID();
const tableSessionId = randomUUID();
let personalCode;

function percentile(values, ratio) {
  const sorted = [...values].sort((a, b) => a - b);
  return sorted[Math.min(sorted.length - 1, Math.ceil(sorted.length * ratio) - 1)] ?? 0;
}

function summarize(name, concurrency, samples) {
  const durations = samples.map((sample) => sample.durationMs);
  const successes = samples.filter((sample) => sample.ok).length;
  return {
    name,
    concurrency,
    requests: samples.length,
    successes,
    errors: samples.length - successes,
    successRate: Number((successes / samples.length).toFixed(4)),
    p50Ms: Number(percentile(durations, 0.5).toFixed(2)),
    p95Ms: Number(percentile(durations, 0.95).toFixed(2)),
    p99Ms: Number(percentile(durations, 0.99).toFixed(2)),
    maxMs: Number(Math.max(...durations).toFixed(2)),
    statuses: Object.fromEntries(
      [...new Set(samples.map((sample) => sample.status))].map((status) => [
        status,
        samples.filter((sample) => sample.status === status).length,
      ]),
    ),
  };
}

async function timedFetch(url, init) {
  const start = performance.now();
  try {
    const response = await fetch(url, init);
    await response.arrayBuffer();
    return { ok: response.ok, status: response.status, durationMs: performance.now() - start, headers: response.headers };
  } catch (error) {
    return { ok: false, status: "NETWORK_ERROR", durationMs: performance.now() - start, error: error.message };
  }
}

function cookieHeader(headers) {
  const values = typeof headers.getSetCookie === "function" ? headers.getSetCookie() : [headers.get("set-cookie")].filter(Boolean);
  return values.map((value) => value.split(";", 1)[0]).join("; ");
}

async function choosePersonalCode() {
  const { data, error } = await db.from("staff").select("code_lookup");
  if (error) throw error;
  const used = new Set(data.map((row) => row.code_lookup));
  for (let value = 999; value >= 0; value -= 1) {
    const code = String(value).padStart(3, "0");
    const lookup = createHash("sha256").update(code).digest("hex");
    if (!used.has(lookup)) return { code, lookup };
  }
  throw new Error("no temporary staff code is available");
}

async function chooseTableCode() {
  const { data, error } = await db.from("physical_tables").select("code").like("code", "Z%");
  if (error) throw error;
  const used = new Set(data.map((row) => row.code));
  for (let value = 99; value >= 90; value -= 1) {
    const code = `Z${value}`;
    if (!used.has(code)) return code;
  }
  throw new Error("no temporary table code is available");
}

async function setup() {
  const [{ code, lookup }, tableCode] = await Promise.all([choosePersonalCode(), chooseTableCode()]);
  personalCode = code;
  const codeHash = await bcrypt.hash(code, 10);
  const { error: staffError } = await db.from("staff").insert({
    id: staffId,
    display_name: `P8 Load ${runId}`,
    code_lookup: lookup,
    code_hash: codeHash,
  });
  if (staffError) throw staffError;
  const { error: tableError } = await db.from("physical_tables").insert({
    id: tableId,
    code: tableCode,
    label: "P8 load table",
    zone: "Z",
    kind: "GENERAL",
    capacity: 4,
    x: 90,
    y: 90,
    width: 8,
    height: 8,
  });
  if (tableError) throw tableError;
  const { error: sessionError } = await db.from("table_sessions").insert({
    id: tableSessionId,
    physical_table_id: tableId,
    opened_by_staff_id: staffId,
  });
  if (sessionError) throw sessionError;
}

async function cleanup() {
  const { data: sessions } = await db.from("staff_sessions").select("auth_user_id").eq("staff_id", staffId);
  for (const session of sessions ?? []) await db.auth.admin.deleteUser(session.auth_user_id);
  await db.from("table_sessions").delete().eq("id", tableSessionId);
  await db.from("physical_tables").delete().eq("id", tableId);
  await db.from("staff").delete().eq("id", staffId);
}

async function loginUsers(concurrency) {
  const responses = await Promise.all(
    Array.from({ length: concurrency }, () =>
      timedFetch(`${targetUrl}/api/auth/staff/login`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ accessCode, personalCode }),
      }),
    ),
  );
  const cookies = responses.filter((response) => response.ok).map((response) => cookieHeader(response.headers));
  if (cookies.length !== concurrency || cookies.some((cookie) => !cookie)) {
    throw new Error(`only ${cookies.length}/${concurrency} staff logins produced cookies`);
  }
  return { summary: summarize("staff_login", concurrency, responses), cookies };
}

async function measureRoute(name, path, cookies, rounds = 3) {
  const samples = [];
  for (let round = 0; round < rounds; round += 1) {
    samples.push(
      ...(await Promise.all(
        cookies.map((cookie) => timedFetch(`${targetUrl}${path}`, { headers: { cookie } })),
      )),
    );
  }
  return summarize(name, cookies.length, samples);
}

try {
  await setup();
  const checks = [];
  for (const concurrency of [10, 20]) {
    const { summary, cookies } = await loginUsers(concurrency);
    checks.push(summary);
    checks.push(await measureRoute("auth_me", "/api/auth/me", cookies));
    checks.push(await measureRoute("tables_overview", "/tables", cookies));
    checks.push(await measureRoute("table_detail", `/tables/${tableId}`, cookies));
    checks.push(await measureRoute("order_workspace", `/tables/${tableId}/order`, cookies));
  }
  const failed = checks.some((check) => check.errors > 0);
  console.log(
    JSON.stringify(
      {
        runId,
        targetUrl,
        environment: { node: process.version, platform: process.platform, arch: process.arch },
        passed: !failed,
        checks,
      },
      null,
      2,
    ),
  );
  if (failed) process.exitCode = 1;
} catch (error) {
  console.error(JSON.stringify({ runId, targetUrl, passed: false, error: error.message }, null, 2));
  process.exitCode = 1;
} finally {
  await cleanup();
}
