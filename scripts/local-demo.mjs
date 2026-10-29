import { createHash, randomBytes } from "node:crypto";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import bcrypt from "bcryptjs";
import { createClient } from "@supabase/supabase-js";

const command = process.argv[2];
const root = resolve(import.meta.dirname, "..");
const credentialsPath = resolve(root, ".env.demo.local");
const backupDir = resolve(root, ".demo-backups");
const marker = "[DEMO] 임원진 시연";
const adminEmail = "demo-admin@alpha-chi.local";
const ids = {
  staff: "d0000000-0000-4000-8000-000000000001",
  tables: [
    "d1000000-0000-4000-8000-000000000001",
    "d1000000-0000-4000-8000-000000000002",
    "d1000000-0000-4000-8000-000000000003",
  ],
  sessions: [
    "d2000000-0000-4000-8000-000000000001",
    "d2000000-0000-4000-8000-000000000002",
  ],
};

if (!new Set(["prepare", "reset", "verify", "credentials", "cleanup"]).has(command)) {
  throw new Error("usage: node scripts/local-demo.mjs prepare|reset|verify|credentials|cleanup");
}

function parseEnv(path) {
  if (!existsSync(path)) return {};
  return Object.fromEntries(readFileSync(path, "utf8").split(/\r?\n/).flatMap((line) => {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) return [];
    const index = trimmed.indexOf("=");
    if (index < 1) return [];
    return [[trimmed.slice(0, index), trimmed.slice(index + 1)]];
  }));
}

function localStatus() {
  const raw = execFileSync("npx", ["supabase", "status", "-o", "json"], { cwd: root, encoding: "utf8" });
  const start = raw.indexOf("{");
  if (start < 0) throw new Error("local Supabase status did not return JSON");
  return JSON.parse(raw.slice(start));
}

function assertLocal(status) {
  const url = new URL(status.API_URL);
  if (!["127.0.0.1", "localhost"].includes(url.hostname) || url.port !== "54321") {
    throw new Error(`refusing non-local Supabase target: ${url.origin}`);
  }
  if (existsSync(resolve(root, "supabase/.temp/project-ref"))) {
    throw new Error("refusing demo writes while a remote Supabase project link exists");
  }
  const config = readFileSync(resolve(root, "supabase/config.toml"), "utf8");
  if (!config.includes('project_id = "alpha-chi-event-pos"')) throw new Error("unexpected Supabase project_id");
}

function randomSecret(length = 18) {
  return randomBytes(length).toString("base64url");
}

function writeCredentials(values) {
  writeFileSync(credentialsPath, [
    "# Local demo credentials only. This file is ignored by Git.",
    `STAFF_SHARED_ACCESS_CODE=${values.sharedCode}`,
    `DEMO_STAFF_PERSONAL_CODE=${values.personalCode}`,
    `DEMO_ADMIN_EMAIL=${adminEmail}`,
    `DEMO_ADMIN_PASSWORD=${values.adminPassword}`,
    "",
  ].join("\n"), { mode: 0o600 });
}

function printCredentials(values) {
  console.log(JSON.stringify({
    staff: { sharedAccessCode: values.sharedCode, personalCode: values.personalCode },
    admin: { email: adminEmail, password: values.adminPassword, mfaRequired: false },
    source: ".env.demo.local (Git ignored, local demo only)",
  }, null, 2));
}

async function expectOk(promise, label) {
  const { data, error } = await promise;
  if (error) throw new Error(`${label}: ${error.code ?? "error"} ${error.message}`);
  return data;
}

function makeDb(status) {
  return createClient(status.API_URL, status.SERVICE_ROLE_KEY, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
}

async function cleanup(db) {
  const staffSessions = await expectOk(db.from("staff_sessions").select("auth_user_id").eq("staff_id", ids.staff), "find demo staff sessions");
  for (const row of staffSessions) await db.auth.admin.deleteUser(row.auth_user_id);

  const adminProfiles = await expectOk(db.from("admin_profiles").select("auth_user_id").eq("email", adminEmail), "find demo admin");
  for (const row of adminProfiles) await db.auth.admin.deleteUser(row.auth_user_id);
  const users = await db.auth.admin.listUsers({ page: 1, perPage: 1000 });
  if (users.error) throw new Error(`find orphaned demo admin: ${users.error.message}`);
  for (const user of users.data.users.filter((candidate) => candidate.email === adminEmail)) {
    await db.auth.admin.deleteUser(user.id);
  }

  const tableSessions = await expectOk(
    db.from("table_sessions").select("id").in("physical_table_id", ids.tables),
    "find demo table sessions",
  );
  const sessionIds = [...new Set([...ids.sessions, ...tableSessions.map((row) => row.id)])];
  const orders = await expectOk(db.from("orders").select("id").in("table_session_id", sessionIds), "find demo orders");
  const orderIds = orders.map((row) => row.id);
  const items = orderIds.length > 0
    ? await expectOk(db.from("order_items").select("id").in("order_id", orderIds), "find demo order items")
    : [];
  const itemIds = items.map((row) => row.id);
  const benefits = await expectOk(db.from("benefit_applications").select("id").in("table_session_id", sessionIds), "find demo benefits");
  const benefitIds = benefits.map((row) => row.id);

  if (benefitIds.length > 0) await expectOk(db.from("benefit_coin_reclaims").delete().in("benefit_application_id", benefitIds), "delete demo coin reclaims");
  if (itemIds.length > 0) {
    await expectOk(db.from("benefit_allocations").delete().in("order_item_id", itemIds), "delete demo benefit allocations");
    await expectOk(db.from("order_item_fulfillments").delete().in("order_item_id", itemIds), "delete demo fulfillments");
  }
  await expectOk(db.from("coin_transactions").delete().in("table_session_id", sessionIds), "delete demo coin ledger");
  await expectOk(db.from("benefit_applications").delete().in("table_session_id", sessionIds), "delete demo benefits");
  await expectOk(db.from("payments").delete().in("table_session_id", sessionIds), "delete demo payments");
  if (itemIds.length > 0) await expectOk(db.from("order_items").delete().in("id", itemIds), "delete demo items");
  if (orderIds.length > 0) await expectOk(db.from("orders").delete().in("id", orderIds), "delete demo orders");
  await expectOk(db.from("table_sessions").delete().in("id", sessionIds), "delete demo sessions");
  await expectOk(db.from("physical_tables").delete().in("id", ids.tables), "delete demo tables");
  await expectOk(db.from("staff").delete().eq("id", ids.staff), "delete demo staff");
}

async function choosePersonalCode(db, preferred) {
  const rows = await expectOk(db.from("staff").select("code_lookup").neq("id", ids.staff), "load staff code lookups");
  const used = new Set(rows.map((row) => row.code_lookup));
  const candidates = [preferred, ...Array.from({ length: 1000 }, (_, index) => String(999 - index).padStart(3, "0"))];
  for (const code of candidates) {
    if (!/^\d{3}$/.test(code ?? "")) continue;
    const lookup = createHash("sha256").update(code).digest("hex");
    if (!used.has(lookup)) return { code, lookup };
  }
  throw new Error("no unused three-digit local demo staff code is available");
}

async function chooseTableCodes(db) {
  const rows = await expectOk(db.from("physical_tables").select("id, code").not("id", "in", `(${ids.tables.join(",")})`), "load table codes");
  const used = new Set(rows.map((row) => row.code));
  const available = Array.from({ length: 30 }, (_, index) => `Z${String(99 - index).padStart(2, "0")}`).filter((code) => !used.has(code));
  if (available.length < 3) throw new Error("three unused Z table codes are required for the local demo");
  return available.slice(0, 3);
}

async function createFixture(db, credentials) {
  const { code, lookup } = await choosePersonalCode(db, credentials.personalCode);
  credentials.personalCode = code;
  const tableCodes = await chooseTableCodes(db);

  await expectOk(db.from("staff").insert({
    id: ids.staff,
    display_name: `${marker} 직원`,
    code_lookup: lookup,
    code_hash: await bcrypt.hash(code, 10),
  }), "create demo staff");
  await expectOk(db.from("physical_tables").insert(ids.tables.map((id, index) => ({
    id,
    code: tableCodes[index],
    label: [`${marker} 빈 테이블`, `${marker} 주문 진행`, `${marker} 결제 완료`][index],
    zone: "Z",
    kind: "GENERAL",
    capacity: 4,
    x: 8 + index * 26,
    y: 82,
    width: 18,
    height: 12,
  }))), "create demo tables");

  const admin = await db.auth.admin.createUser({ email: adminEmail, password: credentials.adminPassword, email_confirm: true });
  if (admin.error || !admin.data.user) throw new Error(`create demo admin: ${admin.error?.message ?? "missing user"}`);
  await expectOk(db.from("admin_profiles").insert({
    auth_user_id: admin.data.user.id,
    email: adminEmail,
    mfa_required: false,
  }), "create demo admin profile");

  await expectOk(db.from("table_sessions").insert([
    { id: ids.sessions[0], physical_table_id: ids.tables[1], opened_by_staff_id: ids.staff },
    { id: ids.sessions[1], physical_table_id: ids.tables[2], opened_by_staff_id: ids.staff },
  ]), "create demo sessions");

  const openOrder = await expectOk(db.rpc("place_order", {
    p_table_session_id: ids.sessions[0], p_staff_id: ids.staff,
    p_items: [{ menu_item_id: "20000000-0000-4000-8000-000000000001", quantity: 2 }],
    p_notes: "[DEMO] 한 개 먼저 제공", p_idempotency_key: "demo-open-order-v1",
  }), "create open demo order");
  const openOrderId = openOrder[0].order_id;
  const openItem = await expectOk(db.from("order_items").select("id").eq("order_id", openOrderId).single(), "load open demo item");
  await expectOk(db.rpc("record_order_item_fulfillment", {
    p_order_item_id: openItem.id, p_component_menu_item_id: null, p_quantity: 1,
    p_staff_id: ids.staff, p_idempotency_key: "demo-open-fulfill-v1",
  }), "record demo partial fulfillment");
  await expectOk(db.rpc("record_coin_issue", {
    p_order_item_id: openItem.id, p_quantity: 1, p_staff_id: ids.staff,
    p_idempotency_key: "demo-open-coin-v1",
  }), "record demo coin issue");

  await expectOk(db.rpc("place_order", {
    p_table_session_id: ids.sessions[1], p_staff_id: ids.staff,
    p_items: [
      { menu_item_id: "20000000-0000-4000-8000-000000000002", quantity: 1 },
      { menu_item_id: "20000000-0000-4000-8000-000000000029", quantity: 2 },
    ],
    p_notes: "[DEMO] 결제 완료 표본", p_idempotency_key: "demo-paid-order-v1",
  }), "create paid demo order");
  await expectOk(db.rpc("begin_checkout", { p_table_session_id: ids.sessions[1], p_staff_id: ids.staff }), "begin demo checkout");
  await expectOk(db.rpc("apply_member_percent_discount", {
    p_table_session_id: ids.sessions[1], p_staff_id: ids.staff, p_idempotency_key: "demo-discount-v1",
  }), "apply demo discount");
  const session = await expectOk(db.from("table_sessions").select("version").eq("id", ids.sessions[1]).single(), "load demo checkout version");
  await expectOk(db.rpc("complete_checkout", {
    p_table_session_id: ids.sessions[1], p_expected_version: session.version, p_transfer_confirmed: true,
    p_staff_id: ids.staff, p_idempotency_key: "demo-payment-v1",
  }), "complete demo payment");

  return { tableCodes, openSessionId: ids.sessions[0], closedSessionId: ids.sessions[1] };
}

function ensureBaselineBackup() {
  mkdirSync(backupDir, { recursive: true });
  const markerPath = resolve(backupDir, "BASELINE");
  if (existsSync(markerPath)) return readFileSync(markerPath, "utf8").trim();
  const stamp = new Date().toISOString().replace(/[-:.]/g, "");
  const filename = `pre-demo-${stamp}.dump`;
  const containerFile = `/tmp/${filename}`;
  execFileSync("docker", ["exec", "supabase_db_alpha-chi-event-pos", "pg_dump", "-U", "postgres", "-d", "postgres", "-Fc", "-f", containerFile], { stdio: "inherit" });
  execFileSync("docker", ["cp", `supabase_db_alpha-chi-event-pos:${containerFile}`, resolve(backupDir, filename)], { stdio: "inherit" });
  execFileSync("docker", ["exec", "supabase_db_alpha-chi-event-pos", "pg_restore", "--list", containerFile], { stdio: "ignore" });
  writeFileSync(markerPath, `${filename}\n`);
  return filename;
}

const status = localStatus();
assertLocal(status);
const db = makeDb(status);
const saved = parseEnv(credentialsPath);
const credentials = {
  sharedCode: saved.STAFF_SHARED_ACCESS_CODE || `DEMO-${randomSecret(8)}`,
  personalCode: saved.DEMO_STAFF_PERSONAL_CODE || "999",
  adminPassword: saved.DEMO_ADMIN_PASSWORD || `Demo-${randomSecret(16)}-aA1!`,
};

if (command === "credentials") {
  if (!existsSync(credentialsPath)) throw new Error("run npm run demo:prepare first");
  printCredentials(credentials);
} else if (command === "verify") {
  const [staff, tables, sessions, payments, admin] = await Promise.all([
    expectOk(db.from("staff").select("id").eq("id", ids.staff), "verify staff"),
    expectOk(db.from("physical_tables").select("id, code, label").in("id", ids.tables).order("code"), "verify tables"),
    expectOk(db.from("table_sessions").select("id, status").in("id", ids.sessions), "verify sessions"),
    expectOk(db.from("payments").select("id, status, collected_amount").in("table_session_id", ids.sessions), "verify payments"),
    expectOk(db.from("admin_profiles").select("email, is_active").eq("email", adminEmail), "verify admin"),
  ]);
  if (staff.length !== 1 || tables.length !== 3 || sessions.length !== 2 || payments.length !== 1 || admin.length !== 1) {
    throw new Error("local demo fixture is incomplete");
  }
  console.log(JSON.stringify({ localTarget: status.API_URL, staff: staff.length, tables, sessions, payments, admin }, null, 2));
} else if (command === "cleanup") {
  await cleanup(db);
  console.log(JSON.stringify({ command, localTarget: status.API_URL, removedOnlyDemoIds: true }));
} else {
  const backup = ensureBaselineBackup();
  await cleanup(db);
  const fixture = await createFixture(db, credentials);
  writeCredentials(credentials);
  console.log(JSON.stringify({
    command,
    localTarget: status.API_URL,
    backup,
    fixture,
    credentials: "stored in .env.demo.local; use npm run demo:credentials when needed",
  }, null, 2));
}
