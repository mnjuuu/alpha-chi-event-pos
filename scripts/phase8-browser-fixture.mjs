import { createHash, randomUUID } from "node:crypto";
import bcrypt from "bcryptjs";
import { createClient } from "@supabase/supabase-js";

const command = process.argv[2];
const apiUrl = process.env.API_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceRoleKey = process.env.SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY;
const marker = "P8 browser fixture";
const adminEmail = "p8-browser-admin@example.test";

if (!apiUrl || !serviceRoleKey || !["setup", "cleanup"].includes(command)) {
  throw new Error("usage: API_URL=... SERVICE_ROLE_KEY=... node scripts/phase8-browser-fixture.mjs setup|cleanup");
}

const db = createClient(apiUrl, serviceRoleKey, { auth: { autoRefreshToken: false, persistSession: false } });

async function expectOk(promise, label) {
  const { data, error } = await promise;
  if (error) throw new Error(`${label}: ${error.message}`);
  return data;
}

async function cleanup() {
  const adminProfiles = await expectOk(db.from("admin_profiles").select("auth_user_id").eq("email", adminEmail), "find admin");
  for (const profile of adminProfiles) await db.auth.admin.deleteUser(profile.auth_user_id);
  const staffRows = await expectOk(db.from("staff").select("id").eq("display_name", marker), "find staff");
  const staffIds = staffRows.map((row) => row.id);
  if (staffIds.length > 0) {
    const sessions = await expectOk(db.from("staff_sessions").select("auth_user_id").in("staff_id", staffIds), "find auth users");
    for (const session of sessions) await db.auth.admin.deleteUser(session.auth_user_id);
  }

  const tables = await expectOk(db.from("physical_tables").select("id").eq("label", marker), "find tables");
  const tableIds = tables.map((row) => row.id);
  const tableSessions = tableIds.length > 0
    ? await expectOk(db.from("table_sessions").select("id").in("physical_table_id", tableIds), "find table sessions")
    : [];
  const tableSessionIds = tableSessions.map((row) => row.id);
  const orders = tableSessionIds.length > 0
    ? await expectOk(db.from("orders").select("id").in("table_session_id", tableSessionIds), "find orders")
    : [];
  const orderIds = orders.map((row) => row.id);
  const items = orderIds.length > 0
    ? await expectOk(db.from("order_items").select("id").in("order_id", orderIds), "find order items")
    : [];
  const itemIds = items.map((row) => row.id);
  const benefits = tableSessionIds.length > 0
    ? await expectOk(db.from("benefit_applications").select("id").in("table_session_id", tableSessionIds), "find benefits")
    : [];
  const benefitIds = benefits.map((row) => row.id);

  if (benefitIds.length > 0) await db.from("benefit_coin_reclaims").delete().in("benefit_application_id", benefitIds);
  if (itemIds.length > 0) {
    await db.from("benefit_allocations").delete().in("order_item_id", itemIds);
    await db.from("order_item_fulfillments").delete().in("order_item_id", itemIds);
  }
  if (tableSessionIds.length > 0) {
    await db.from("coin_transactions").delete().in("table_session_id", tableSessionIds);
    await db.from("benefit_applications").delete().in("table_session_id", tableSessionIds);
    await db.from("payments").delete().in("table_session_id", tableSessionIds);
  }
  if (itemIds.length > 0) await db.from("order_items").delete().in("id", itemIds);
  if (orderIds.length > 0) await db.from("orders").delete().in("id", orderIds);
  if (tableSessionIds.length > 0) await db.from("table_sessions").delete().in("id", tableSessionIds);
  if (tableIds.length > 0) await db.from("physical_tables").delete().in("id", tableIds);
  if (staffIds.length > 0) await db.from("staff").delete().in("id", staffIds);
  return { removedAdmins: adminProfiles.length, removedStaff: staffIds.length, removedTables: tableIds.length, removedSessions: tableSessionIds.length };
}

async function choosePersonalCode() {
  const rows = await expectOk(db.from("staff").select("code_lookup"), "load staff codes");
  const used = new Set(rows.map((row) => row.code_lookup));
  for (let value = 999; value >= 0; value -= 1) {
    const code = String(value).padStart(3, "0");
    const lookup = createHash("sha256").update(code).digest("hex");
    if (!used.has(lookup)) return { code, lookup };
  }
  throw new Error("no temporary staff code is available");
}

if (command === "cleanup") {
  console.log(JSON.stringify({ command, ...(await cleanup()) }));
} else {
  await cleanup();
  const { code, lookup } = await choosePersonalCode();
  const existingCodes = await expectOk(db.from("physical_tables").select("code").like("code", "Z%"), "load table codes");
  const usedCodes = new Set(existingCodes.map((row) => row.code));
  const tableCode = Array.from({ length: 90 }, (_, index) => `Z${String(89 - index).padStart(2, "0")}`)
    .find((candidate) => !usedCodes.has(candidate));
  if (!tableCode) throw new Error("no temporary table code is available");

  const staffId = randomUUID();
  const tableId = randomUUID();
  const adminPassword = `P8-${randomUUID()}-aA1!`;
  await expectOk(db.from("staff").insert({
    id: staffId,
    display_name: marker,
    code_lookup: lookup,
    code_hash: await bcrypt.hash(code, 10),
  }), "create staff");
  await expectOk(db.from("physical_tables").insert({
    id: tableId,
    code: tableCode,
    label: marker,
    zone: "Z",
    kind: "GENERAL",
    capacity: 4,
    x: 90,
    y: 90,
    width: 8,
    height: 8,
  }), "create table");
  const admin = await db.auth.admin.createUser({ email: adminEmail, password: adminPassword, email_confirm: true });
  if (admin.error || !admin.data.user) throw new Error(`create admin: ${admin.error?.message ?? "missing user"}`);
  await expectOk(db.from("admin_profiles").insert({
    auth_user_id: admin.data.user.id,
    email: adminEmail,
    mfa_required: false,
  }), "create admin profile");
  console.log(JSON.stringify({ command, personalCode: code, tableCode, tableId, adminEmail, adminPassword }));
}
