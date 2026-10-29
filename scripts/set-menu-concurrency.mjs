import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { createClient } from "@supabase/supabase-js";

const root = fileURLToPath(new URL("..", import.meta.url));
const raw = execFileSync("npx", ["supabase", "status", "-o", "json"], { cwd: root, encoding: "utf8" });
const status = JSON.parse(raw.slice(raw.indexOf("{")));
const url = new URL(status.API_URL);
if (!["127.0.0.1", "localhost"].includes(url.hostname)) throw new Error(`refusing non-local target ${url.origin}`);

const db = createClient(status.API_URL, status.SERVICE_ROLE_KEY, { auth: { autoRefreshToken: false, persistSession: false } });
const tableId = "e3000000-0000-4000-8000-000000000001";
const sessionId = "e4000000-0000-4000-8000-000000000001";
const staffId = "00000000-0000-4000-8000-000000000001";
const setA = "20000000-0000-4000-8000-000000000023";

async function ok(promise, label) {
  const { data, error } = await promise;
  if (error) throw new Error(`${label}: ${error.code ?? "error"} ${error.message}`);
  return data;
}

async function cleanup() {
  const orders = await ok(db.from("orders").select("id").eq("table_session_id", sessionId), "find orders");
  const orderIds = orders.map((row) => row.id);
  const items = orderIds.length ? await ok(db.from("order_items").select("id").in("order_id", orderIds), "find items") : [];
  const itemIds = items.map((row) => row.id);
  if (itemIds.length) await ok(db.from("order_item_fulfillments").delete().in("order_item_id", itemIds), "delete fulfillments");
  await ok(db.from("coin_transactions").delete().eq("table_session_id", sessionId), "delete coin ledger");
  if (itemIds.length) await ok(db.from("order_items").delete().in("id", itemIds), "delete items");
  if (orderIds.length) await ok(db.from("orders").delete().in("id", orderIds), "delete orders");
  await ok(db.from("table_sessions").delete().eq("id", sessionId), "delete session");
  await ok(db.from("physical_tables").delete().eq("id", tableId), "delete table");
}

async function redeem(args) {
  const first = await db.rpc("redeem_coins_with_options", args);
  return first.error && ["23505", "40001", "55000"].includes(first.error.code)
    ? db.rpc("redeem_coins_with_options", args)
    : first;
}

try {
  await cleanup();
  await ok(db.from("physical_tables").insert({ id: tableId, code: "X78", label: "set concurrency test", zone: "X", kind: "GENERAL", capacity: 4, x: 1, y: 1, width: 10, height: 10 }), "create table");
  await ok(db.from("table_sessions").insert({ id: sessionId, physical_table_id: tableId, opened_by_staff_id: staffId }), "create session");

  const duplicateKey = `set-concurrent-duplicate-${Date.now()}`;
  const duplicate = await Promise.all(Array.from({ length: 10 }, () => redeem({
    p_table_session_id: sessionId, p_menu_item_id: setA, p_quantity: 1,
    p_options: { chickenFlavor: "SOY" }, p_staff_id: staffId, p_idempotency_key: duplicateKey,
  })));
  if (duplicate.some((result) => result.error)) throw new Error(`duplicate calls failed: ${JSON.stringify(duplicate.map((result) => result.error))}`);
  const { count: duplicateRows } = await db.from("coin_transactions").select("id", { count: "exact", head: true }).eq("idempotency_key", duplicateKey);
  if (duplicateRows !== 1) throw new Error(`duplicate redemption created ${duplicateRows} ledger rows`);

  const keys = Array.from({ length: 8 }, (_, index) => `set-concurrent-distinct-${Date.now()}-${index}`);
  const distinct = await Promise.all(keys.map((key) => redeem({
    p_table_session_id: sessionId, p_menu_item_id: setA, p_quantity: 1,
    p_options: { chickenFlavor: "SPICY" }, p_staff_id: staffId, p_idempotency_key: key,
  })));
  if (distinct.some((result) => result.error)) throw new Error(`distinct calls failed: ${JSON.stringify(distinct.map((result) => result.error))}`);
  const rows = await ok(db.from("coin_transactions").select("delta, order_items(option_snapshot)").in("idempotency_key", keys), "load ledgers");
  if (rows.length !== 8 || rows.some((row) => row.delta !== -3)) throw new Error("concurrent set redemption ledger mismatch");
  if (rows.some((row) => row.order_items?.option_snapshot?.chickenFlavor !== "SPICY")) throw new Error("concurrent option snapshot mismatch");

  console.log(JSON.stringify({ target: status.API_URL, duplicateRequests: 10, duplicateRows, distinctRequests: 8, distinctRows: rows.length, coinDeltaEach: -3 }));
} finally {
  await cleanup();
}
