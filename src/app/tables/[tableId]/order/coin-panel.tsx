"use client";

import { useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { formatOrderTime, type CoinTransactionRecord, type MenuItem, type OrderRecord } from "@/lib/orders/model";
import { optionSelectionComplete, type SetMenuOptions } from "@/lib/orders/options";
import { SetOptionFields } from "./set-option-fields";
import styles from "./order.module.css";

export function CoinPanel({ tableSessionId, canMutate, menuItems, orders, coinBalance, coinTransactions }: {
  tableSessionId: string; canMutate: boolean; menuItems: MenuItem[]; orders: OrderRecord[]; coinBalance: number;
  coinTransactions: CoinTransactionRecord[];
}) {
  const router = useRouter();
  const [pending, setPending] = useState(false);
  const [message, setMessage] = useState("");
  const [delta, setDelta] = useState("");
  const [reason, setReason] = useState("");
  const [redemptionOptions, setRedemptionOptions] = useState<Record<string, SetMenuOptions>>({});
  const retryKey = useRef<string | null>(null);
  const menuById = new Map(menuItems.map((menu) => [menu.id, menu]));
  // Coins are issued when an order is confirmed. A shortfall only appears in
  // edge cases (e.g. coupon bottles that became paid again after reopening checkout).
  const earnable = orders.flatMap((order) => order.status === "CONFIRMED" ? order.items.flatMap((item) => {
    const remaining = item.quantity - item.cancelledQuantity - item.issuedCoinQuantity;
    return item.itemType === "PAID" && item.coinEarnPerUnit > 0 && remaining > 0 ? [{ item, remaining }] : [];
  }) : []);
  const latestOrder = [...orders].filter((order) => order.status === "CONFIRMED" && order.items.some((item) => item.itemType === "PAID"))
    .sort((a, b) => b.createdAt.localeCompare(a.createdAt))[0];
  const latestItemIds = new Set(latestOrder?.items.map((item) => item.id) ?? []);
  const latestOrderEarned = coinTransactions
    .filter((entry) => entry.orderItemId !== null && latestItemIds.has(entry.orderItemId) && (entry.transactionType === "EARN" || entry.transactionType === "CORRECTION"))
    .reduce((sum, entry) => sum + entry.delta, 0);
  const totalIssued = coinTransactions
    .filter((entry) => entry.transactionType === "EARN")
    .reduce((sum, entry) => sum + entry.delta, 0);
  const redeemable = menuItems.filter((menu) => menu.coinRedeemCost !== null);

  async function request(path: string, body: Record<string, unknown>, success: string) {
    if (pending) return;
    const idempotencyKey = retryKey.current ?? crypto.randomUUID();
    retryKey.current = idempotencyKey; setPending(true); setMessage("");
    try {
      const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ ...body, idempotencyKey }) });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) { setMessage(result.error ?? "처리하지 못했습니다."); return; }
      retryKey.current = null; setMessage(success); setDelta(""); setReason(""); router.refresh();
    } catch { setMessage("연결을 확인한 뒤 같은 요청을 다시 시도해 주세요."); }
    finally { setPending(false); }
  }

  return <section className={`${styles.history} ${styles.coinPanel}`} aria-labelledby="coin-title">
    <div className={styles.sectionTitle}><div><p className={styles.eyebrow}>주문 확정 즉시 지급</p><h2 id="coin-title">코인 원장</h2></div><span>{coinBalance}</span></div>
    <dl className={styles.coinSummary}><div><dt>이번 주문 적립</dt><dd>{latestOrderEarned}개</dd></div><div><dt>누적 지급</dt><dd>{totalIssued}개</dd></div><div><dt>현재 사용 가능 잔액</dt><dd>{coinBalance}개</dd></div></dl>
    <div className={styles.coinActions}>
      <div><h3>미지급 보정</h3>{earnable.length === 0 ? <p>모든 주문 코인이 지급되었습니다.</p> : earnable.map(({ item, remaining }) => <button key={item.id} type="button" disabled={!canMutate || pending} onClick={() => request("/api/coins/issue", { orderItemId: item.id, quantity: 1 }, `${item.name} 코인을 보정 지급했습니다.`)}>{item.name} · {remaining}개 미지급 (+{item.coinEarnPerUnit})</button>)}</div>
      <div><h3>코인 교환</h3>{redeemable.map((menu) => <div className={styles.redemptionItem} key={menu.id}>
        <strong>{menu.name} · {menu.coinRedeemCost}코인</strong>
        <SetOptionFields menu={menu} menuItems={menuItems} value={redemptionOptions[menu.id]} disabled={!canMutate || pending} onChange={(options) => { retryKey.current = null; setRedemptionOptions((current) => ({ ...current, [menu.id]: options })); }} />
        <button type="button" disabled={!canMutate || pending || !optionSelectionComplete(menu.sku, redemptionOptions[menu.id])} onClick={() => request("/api/coins/redeem", { tableSessionId, menuItemId: menu.id, quantity: 1, options: redemptionOptions[menu.id] }, `${menu.name}을(를) 교환했습니다.`)}>1개 교환</button>
      </div>)}<p>잔액이 부족해도 교환 가능하며 원장은 음수가 될 수 있습니다.</p></div>
      <div><h3>수동 조정</h3><input type="number" value={delta} onChange={(event) => { retryKey.current = null; setDelta(event.target.value); }} placeholder="예: -1 또는 2" /><input value={reason} maxLength={200} onChange={(event) => { retryKey.current = null; setReason(event.target.value); }} placeholder="필수 사유" /><button type="button" disabled={!canMutate || pending || !Number.isInteger(Number(delta)) || Number(delta) === 0 || reason.trim().length < 2} onClick={() => request("/api/coins/adjust", { tableSessionId, delta: Number(delta), reason }, "코인 원장 조정을 기록했습니다.")}>조정 기록</button></div>
    </div>
    <div className={styles.ledgerList} aria-label="코인 거래 내역">
      <h3>거래 내역</h3>
      {coinTransactions.length === 0 ? <p className={styles.emptyState}>아직 코인 거래가 없습니다.</p> : (
        <ul>
          {coinTransactions.map((transaction) => (
            <li key={transaction.id}>
              <span>
                <strong>{({ EARN: "지급", REDEEM: "사용", CORRECTION: "회수", ADJUST: "수동 조정" } as const)[transaction.transactionType]}</strong>
                <small>{transaction.reason ?? "사유 없음"} · {transaction.staffName}</small>
              </span>
              <span>
                <b className={transaction.delta > 0 ? styles.positiveCoin : styles.negativeCoin}>{transaction.delta > 0 ? "+" : ""}{transaction.delta}C</b>
                <small>{formatOrderTime(transaction.createdAt)}</small>
              </span>
            </li>
          ))}
        </ul>
      )}
    </div>
    {message ? <p className={styles.actionMessage} role="status">{message}</p> : null}
  </section>;
}
