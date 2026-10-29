import { randomUUID } from "node:crypto";
import { createClient } from "@supabase/supabase-js";

const apiUrl = process.env.API_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL;
const serviceRoleKey = process.env.SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY;

if (!apiUrl || !serviceRoleKey) {
  throw new Error("API_URL and SERVICE_ROLE_KEY are required");
}

const db = createClient(apiUrl, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

const runId = `p8-${Date.now()}-${randomUUID().slice(0, 8)}`;
const tableIds = Array.from({ length: 6 }, () => randomUUID());
const sessionIds = Array.from({ length: 6 }, () => randomUUID());
const results = [];

function assert(condition, message, detail) {
  if (!condition) throw new Error(`${message}${detail ? `: ${JSON.stringify(detail)}` : ""}`);
}

async function expectOk(promise, label) {
  const result = await promise;
  if (result.error) throw new Error(`${label}: ${result.error.code ?? "error"} ${result.error.message}`);
  return result.data;
}

async function cleanup() {
  const { data: orders } = await db.from("orders").select("id").in("table_session_id", sessionIds);
  const orderIds = (orders ?? []).map((row) => row.id);
  let itemIds = [];
  if (orderIds.length > 0) {
    const { data: items } = await db.from("order_items").select("id").in("order_id", orderIds);
    itemIds = (items ?? []).map((row) => row.id);
  }
  if (itemIds.length > 0) {
    await db.from("benefit_allocations").delete().in("order_item_id", itemIds);
    await db.from("order_item_fulfillments").delete().in("order_item_id", itemIds);
  }
  await db.from("coin_transactions").delete().in("table_session_id", sessionIds);
  await db.from("benefit_applications").delete().in("table_session_id", sessionIds);
  await db.from("payments").delete().in("table_session_id", sessionIds);
  if (itemIds.length > 0) await db.from("order_items").delete().in("id", itemIds);
  if (orderIds.length > 0) await db.from("orders").delete().in("id", orderIds);
  await db.from("table_sessions").delete().in("id", sessionIds);
  await db.from("physical_tables").delete().in("id", tableIds);
}

async function concurrentRpc(name, argsList, { retryRace = false } = {}) {
  const startedAt = performance.now();
  const settled = await Promise.all(
    argsList.map(async (args) => {
      const start = performance.now();
      const first = await db.rpc(name, args);
      const initialErrorCode = first.error?.code ?? null;
      const response =
        retryRace && ["23505", "40001", "55000"].includes(initialErrorCode)
          ? await db.rpc(name, args)
          : first;
      return { ...response, initialErrorCode, durationMs: performance.now() - start };
    }),
  );
  return { settled, durationMs: performance.now() - startedAt };
}

try {
  const [staffRows, { id: menuItemId }] = await Promise.all([
    expectOk(db.from("staff").select("id").eq("is_active", true).limit(2), "load staff"),
    expectOk(
      db.from("menu_items").select("id").eq("is_active", true).gt("price", 0).limit(1).single(),
      "load menu",
    ),
  ]);
  assert(staffRows.length === 2, "two active staff rows are required");
  const [staffId, secondStaffId] = staffRows.map((row) => row.id);

  const usedCodes = new Set(
    (await expectOk(db.from("physical_tables").select("code").like("code", "Z%"), "load codes")).map(
      (row) => row.code,
    ),
  );
  const codes = Array.from({ length: 10 }, (_, index) => `Z${90 + index}`).filter(
    (code) => !usedCodes.has(code),
  );
  assert(codes.length >= 6, "six temporary table codes are required");

  await expectOk(
    db.from("physical_tables").insert(
      tableIds.map((id, index) => ({
        id,
        code: codes[index],
        label: `P8 concurrency ${index + 1}`,
        zone: "Z",
        kind: "GENERAL",
        capacity: 4,
        x: index * 10,
        y: 90,
        width: 8,
        height: 8,
      })),
    ),
    "create temporary tables",
  );
  await expectOk(
    db.from("table_sessions").insert(
      sessionIds.map((id, index) => ({ id, physical_table_id: tableIds[index], opened_by_staff_id: staffId })),
    ),
    "create temporary sessions",
  );

  const sameTableKeys = Array.from({ length: 8 }, (_, index) => `${runId}-same-${index}`);
  const sameTable = await concurrentRpc(
    "place_order",
    sameTableKeys.map((key) => ({
      p_table_session_id: sessionIds[0],
      p_staff_id: staffId,
      p_items: [{ menu_item_id: menuItemId, quantity: 1 }],
      p_notes: null,
      p_idempotency_key: key,
    })),
  );
  assert(sameTable.settled.every((entry) => !entry.error), "same-table concurrent orders failed", sameTable.settled);
  const { count: sameTableCount } = await db
    .from("orders")
    .select("id", { count: "exact", head: true })
    .in("idempotency_key", sameTableKeys);
  assert(sameTableCount === 8, "same-table concurrent order count mismatch", { sameTableCount });
  results.push({ scenario: "same_table_orders", requests: 8, errors: 0, durationMs: sameTable.durationMs });

  const duplicateOrderKey = `${runId}-order-duplicate`;
  const duplicateOrder = await concurrentRpc(
    "place_order",
    Array.from({ length: 10 }, () => ({
      p_table_session_id: sessionIds[0],
      p_staff_id: staffId,
      p_items: [{ menu_item_id: menuItemId, quantity: 1 }],
      p_notes: null,
      p_idempotency_key: duplicateOrderKey,
    })),
  );
  assert(duplicateOrder.settled.every((entry) => !entry.error), "duplicate order requests failed", duplicateOrder.settled);
  const { count: duplicateOrderCount } = await db
    .from("orders")
    .select("id", { count: "exact", head: true })
    .eq("idempotency_key", duplicateOrderKey);
  assert(duplicateOrderCount === 1, "duplicate order created more than one row", { duplicateOrderCount });
  results.push({ scenario: "duplicate_order", requests: 10, errors: 0, rows: duplicateOrderCount });

  const differentTableKeys = Array.from({ length: 10 }, (_, index) => `${runId}-different-${index}`);
  const differentTables = await concurrentRpc(
    "place_order",
    differentTableKeys.map((key, index) => ({
      p_table_session_id: index % 2 === 0 ? sessionIds[1] : sessionIds[2],
      p_staff_id: staffId,
      p_items: [{ menu_item_id: menuItemId, quantity: 1 }],
      p_notes: null,
      p_idempotency_key: key,
    })),
  );
  assert(differentTables.settled.every((entry) => !entry.error), "different-table orders failed", differentTables.settled);
  results.push({ scenario: "different_table_orders", requests: 10, errors: 0, durationMs: differentTables.durationMs });

  const coinKeys = Array.from({ length: 10 }, (_, index) => `${runId}-coin-${index}`);
  const coinAdjustments = await concurrentRpc(
    "adjust_coins",
    coinKeys.map((key) => ({
      p_table_session_id: sessionIds[0],
      p_delta: 1,
      p_reason: "P8 concurrent adjustment",
      p_staff_id: staffId,
      p_idempotency_key: key,
    })),
  );
  assert(coinAdjustments.settled.every((entry) => !entry.error), "concurrent coin adjustments failed", coinAdjustments.settled);
  const { data: coinRows } = await db.from("coin_transactions").select("delta").in("idempotency_key", coinKeys);
  assert(coinRows?.length === 10 && coinRows.reduce((sum, row) => sum + row.delta, 0) === 10, "coin ledger mismatch", coinRows);
  results.push({ scenario: "coin_adjustments", requests: 10, errors: 0, rows: coinRows.length });

  const duplicateCoinKey = `${runId}-coin-duplicate`;
  const duplicateCoin = await concurrentRpc(
    "adjust_coins",
    Array.from({ length: 10 }, () => ({
      p_table_session_id: sessionIds[0],
      p_delta: 2,
      p_reason: "P8 duplicate adjustment",
      p_staff_id: staffId,
      p_idempotency_key: duplicateCoinKey,
    })),
    { retryRace: true },
  );
  assert(duplicateCoin.settled.every((entry) => !entry.error), "duplicate coin requests failed", duplicateCoin.settled);
  const { count: duplicateCoinCount } = await db
    .from("coin_transactions")
    .select("id", { count: "exact", head: true })
    .eq("idempotency_key", duplicateCoinKey);
  assert(duplicateCoinCount === 1, "duplicate coin request created more than one row", { duplicateCoinCount });
  results.push({ scenario: "duplicate_coin_adjustment", requests: 10, errors: 0, rows: duplicateCoinCount });

  const checkoutOrderKey = `${runId}-checkout-order`;
  await expectOk(
    db.rpc("place_order", {
      p_table_session_id: sessionIds[3],
      p_staff_id: staffId,
      p_items: [{ menu_item_id: menuItemId, quantity: 1 }],
      p_notes: null,
      p_idempotency_key: checkoutOrderKey,
    }),
    "checkout fixture order",
  );
  const checkout = await expectOk(
    db.rpc("begin_checkout", { p_table_session_id: sessionIds[3], p_staff_id: staffId }),
    "begin checkout",
  );
  const expectedVersion = checkout[0].session_version;
  const duplicatePaymentKey = `${runId}-payment-duplicate`;
  const duplicatePayment = await concurrentRpc(
    "complete_checkout",
    Array.from({ length: 10 }, () => ({
      p_table_session_id: sessionIds[3],
      p_expected_version: expectedVersion,
      p_transfer_confirmed: true,
      p_staff_id: staffId,
      p_idempotency_key: duplicatePaymentKey,
    })),
    { retryRace: true },
  );
  assert(duplicatePayment.settled.every((entry) => !entry.error), "duplicate payment requests failed", duplicatePayment.settled);
  const { count: duplicatePaymentCount } = await db
    .from("payments")
    .select("id", { count: "exact", head: true })
    .eq("idempotency_key", duplicatePaymentKey);
  assert(duplicatePaymentCount === 1, "duplicate payment created more than one row", { duplicatePaymentCount });
  results.push({ scenario: "duplicate_payment", requests: 10, errors: 0, rows: duplicatePaymentCount });

  const competingOrderKey = `${runId}-competing-payment-order`;
  await expectOk(
    db.rpc("place_order", {
      p_table_session_id: sessionIds[4],
      p_staff_id: staffId,
      p_items: [{ menu_item_id: menuItemId, quantity: 1 }],
      p_notes: null,
      p_idempotency_key: competingOrderKey,
    }),
    "competing payment fixture order",
  );
  const competingCheckout = await expectOk(
    db.rpc("begin_checkout", { p_table_session_id: sessionIds[4], p_staff_id: staffId }),
    "begin competing checkout",
  );
  const competingPayments = await concurrentRpc("complete_checkout", [
    {
      p_table_session_id: sessionIds[4],
      p_expected_version: competingCheckout[0].session_version,
      p_transfer_confirmed: true,
      p_staff_id: staffId,
      p_idempotency_key: `${runId}-payment-a`,
    },
    {
      p_table_session_id: sessionIds[4],
      p_expected_version: competingCheckout[0].session_version,
      p_transfer_confirmed: true,
      p_staff_id: secondStaffId,
      p_idempotency_key: `${runId}-payment-b`,
    },
  ]);
  const competingSuccesses = competingPayments.settled.filter((entry) => !entry.error);
  const competingFailures = competingPayments.settled.filter((entry) => entry.error);
  assert(
    competingSuccesses.length === 1 && competingFailures.length === 1,
    "two different payment attempts must have one winner",
    competingPayments.settled,
  );
  const { count: competingPaymentCount } = await db
    .from("payments")
    .select("id", { count: "exact", head: true })
    .eq("table_session_id", sessionIds[4])
    .eq("status", "COMPLETED");
  assert(competingPaymentCount === 1, "competing payments created multiple completed rows", {
    competingPaymentCount,
  });
  results.push({
    scenario: "two_staff_competing_payment",
    requests: 2,
    successes: 1,
    controlledConflicts: 1,
    rows: competingPaymentCount,
  });

  await expectOk(
    db.rpc("place_order", {
      p_table_session_id: sessionIds[5],
      p_staff_id: staffId,
      p_items: [{ menu_item_id: menuItemId, quantity: 1 }],
      p_notes: null,
      p_idempotency_key: `${runId}-benefit-order`,
    }),
    "benefit fixture order",
  );
  await expectOk(
    db.rpc("begin_checkout", { p_table_session_id: sessionIds[5], p_staff_id: staffId }),
    "begin benefit checkout",
  );
  const duplicateBenefitKey = `${runId}-benefit-duplicate`;
  const duplicateBenefit = await concurrentRpc(
    "apply_member_percent_discount",
    Array.from({ length: 10 }, () => ({
      p_table_session_id: sessionIds[5],
      p_staff_id: staffId,
      p_idempotency_key: duplicateBenefitKey,
    })),
    { retryRace: true },
  );
  assert(duplicateBenefit.settled.every((entry) => !entry.error), "duplicate benefit requests failed", duplicateBenefit.settled);
  const { count: duplicateBenefitCount } = await db
    .from("benefit_applications")
    .select("id", { count: "exact", head: true })
    .eq("idempotency_key", duplicateBenefitKey);
  assert(duplicateBenefitCount === 1, "duplicate benefit created more than one row", {
    duplicateBenefitCount,
  });
  results.push({ scenario: "duplicate_member_benefit", requests: 10, errors: 0, rows: duplicateBenefitCount });

  console.log(JSON.stringify({ runId, passed: true, results }, null, 2));
} catch (error) {
  console.error(JSON.stringify({ runId, passed: false, results, error: error.message }, null, 2));
  process.exitCode = 1;
} finally {
  await cleanup();
}
