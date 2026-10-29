"use client";

import { useRef, useState, type FormEvent, type ReactNode } from "react";
import { useRouter } from "next/navigation";
import {
  CATEGORY_LABELS,
  MENU_CATEGORIES,
  buildFulfillmentLines,
  formatOrderTime,
  orderTotalLabel,
  type MenuCategoryFilter,
  type MenuItem,
  type OrderItemCancellationRecord,
  type OrderRecord,
} from "@/lib/orders/model";
import type { CancellationReasonCode } from "@/lib/orders/input";
import { formatWon, type TableKind } from "@/lib/tables/model";
import { optionSelectionComplete, optionSnapshotLabel, type SetMenuOptions } from "@/lib/orders/options";
import { SetOptionFields } from "./set-option-fields";
import styles from "./order.module.css";

type Cart = Record<string, number>;

type WorkspaceProps = {
  tableSessionId: string;
  tableKind: TableKind;
  canMutate: boolean;
  menuItems: MenuItem[];
  orders: OrderRecord[];
  cancellations: OrderItemCancellationRecord[];
};

const CANCELLATION_REASON_LABELS: Record<CancellationReasonCode, string> = {
  WRONG_MENU: "다른 메뉴를 잘못 선택함",
  ACCIDENTAL_ADD: "실수로 주문에 추가함",
  DUPLICATE_ORDER: "동일 메뉴가 중복 주문됨",
  CUSTOMER_REQUEST: "고객 요청으로 주문 변경 또는 취소",
  SOLD_OUT: "메뉴 품절 또는 제공 불가",
  OTHER: "기타",
};

type MenuCardProps = {
  menu: MenuItem;
  quantity: number;
  disabled: boolean;
  onChange: (menuId: string, delta: number) => void;
  showCoinEarn: boolean;
  optionFields: ReactNode;
};

function MenuCard({ menu, quantity, disabled, onChange, showCoinEarn, optionFields }: MenuCardProps) {
  return (
    <article className={`${styles.menuCard} ${quantity > 0 ? styles.selectedMenu : ""}`}>
      <div>
        <span className={styles.categoryPill}>{CATEGORY_LABELS[menu.category]}</span>
        <h3>{menu.name}</h3>
        {menu.components.length > 0 ? (
          <p className={styles.components}>
            {menu.components.map((component) => component.name).join(" + ")}
          </p>
        ) : null}
        <strong>{formatWon(menu.price)}</strong>
        {showCoinEarn && menu.coinEarnPerUnit > 0 ? <small>예상 코인 +{menu.coinEarnPerUnit}</small> : null}
      </div>
      {quantity > 0 ? optionFields : null}
      <div className={styles.quantityControl} aria-label={`${menu.name} 수량`}>
        <button
          type="button"
          aria-label={`${menu.name} 1개 줄이기`}
          onClick={() => onChange(menu.id, -1)}
          disabled={disabled || quantity === 0}
        >
          −
        </button>
        <output aria-live="polite">{quantity}</output>
        <button
          type="button"
          aria-label={`${menu.name} 1개 늘리기`}
          onClick={() => onChange(menu.id, 1)}
          disabled={disabled || quantity >= 99}
        >
          +
        </button>
      </div>
    </article>
  );
}

export function OrderWorkspace({
  tableSessionId,
  tableKind,
  canMutate,
  menuItems,
  orders,
  cancellations,
}: WorkspaceProps) {
  const router = useRouter();
  const [category, setCategory] = useState<MenuCategoryFilter>("ALL");
  const [query, setQuery] = useState("");
  const [cart, setCart] = useState<Cart>({});
  const [selections, setSelections] = useState<Record<string, SetMenuOptions>>({});
  const [notes, setNotes] = useState("");
  const [pendingAction, setPendingAction] = useState<string | null>(null);
  const [message, setMessage] = useState("");
  const [cancelSelections, setCancelSelections] = useState<Record<string, number>>({});
  const [cancellationReason, setCancellationReason] = useState<CancellationReasonCode | "">("");
  const [cancellationDetail, setCancellationDetail] = useState("");
  const orderRetryKey = useRef<string | null>(null);
  const cancellationRetryKey = useRef<string | null>(null);
  const fulfillmentRetryKeys = useRef(new Map<string, string>());

  const normalizedQuery = query.trim().toLocaleLowerCase("ko-KR");
  const filteredMenus = menuItems.filter(
    (menu) =>
      (category === "ALL" || menu.category === category) &&
      (!normalizedQuery || menu.name.toLocaleLowerCase("ko-KR").includes(normalizedQuery)),
  );
  const cartRows = menuItems.flatMap((menu) => {
    const quantity = cart[menu.id] ?? 0;
    return quantity > 0 ? [{ menu, quantity, options: selections[menu.id] }] : [];
  });
  const cartQuantity = cartRows.reduce((sum, row) => sum + row.quantity, 0);
  const cartTotal = cartRows.reduce((sum, row) => sum + row.menu.price * row.quantity, 0);
  const estimatedCoins =
    tableKind === "MEETING"
      ? 0
      : cartRows.reduce((sum, row) => sum + row.menu.coinEarnPerUnit * row.quantity, 0);
  const hasMissingOptions = cartRows.some(({ menu, options }) => !optionSelectionComplete(menu.sku, options));
  const cancellableItems = orders.flatMap((order) => order.status === "CONFIRMED" ? order.items.filter((item) =>
    item.itemType === "PAID" && item.quantity > item.cancelledQuantity && item.fulfillments.length === 0 && item.issuedCoinQuantity === 0,
  ) : []);
  const cancellableItemById = new Map(cancellableItems.map((item) => [item.id, item]));
  const selectedCancellationRows = Object.entries(cancelSelections).flatMap(([orderItemId, quantity]) => {
    const item = cancellableItemById.get(orderItemId);
    return item && quantity > 0 ? [{ item, quantity }] : [];
  });
  const cancellationAmount = selectedCancellationRows.reduce((sum, row) => sum + row.item.unitPrice * row.quantity, 0);
  const itemNameById = new Map(orders.flatMap((order) => order.items.map((item) => [item.id, item.name] as const)));

  function changeQuantity(menuId: string, delta: number) {
    orderRetryKey.current = null;
    setCart((current) => {
      const nextQuantity = Math.max(0, Math.min(99, (current[menuId] ?? 0) + delta));
      if (nextQuantity === 0) {
        setSelections((options) => {
          const { [menuId]: _removedOption, ...remaining } = options;
          return remaining;
        });
        const { [menuId]: _removed, ...rest } = current;
        return rest;
      }
      return { ...current, [menuId]: nextQuantity };
    });
  }

  function changeOptions(menuId: string, options: SetMenuOptions) {
    orderRetryKey.current = null;
    setSelections((current) => ({ ...current, [menuId]: options }));
  }

  async function submitOrder(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!canMutate || cartRows.length === 0 || hasMissingOptions || pendingAction) return;

    const retryKey = orderRetryKey.current ?? crypto.randomUUID();
    orderRetryKey.current = retryKey;
    setPendingAction("place-order");
    setMessage("");

    try {
      const response = await fetch("/api/orders", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          tableSessionId,
          items: cartRows.map(({ menu, quantity, options }) => ({ menuItemId: menu.id, quantity, options })),
          notes,
          idempotencyKey: retryKey,
        }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) {
        setMessage(result.error ?? "주문을 저장하지 못했습니다.");
        return;
      }

      orderRetryKey.current = null;
      setCart({});
      setSelections({});
      setNotes("");
      setMessage("주문이 저장되었습니다. 추가 주문을 계속 입력할 수 있습니다.");
      router.refresh();
    } catch {
      setMessage("네트워크 연결을 확인한 후 같은 주문을 다시 전송해 주세요.");
    } finally {
      setPendingAction(null);
    }
  }

  function setCancellationQuantity(orderItemId: string, quantity: number) {
    cancellationRetryKey.current = null;
    const item = cancellableItemById.get(orderItemId);
    if (!item) return;
    const maximum = item.quantity - item.cancelledQuantity;
    setCancelSelections((current) => {
      if (quantity < 1) {
        const { [orderItemId]: _removed, ...remaining } = current;
        return remaining;
      }
      return { ...current, [orderItemId]: Math.min(maximum, quantity) };
    });
  }

  function selectAllCancellableItems() {
    cancellationRetryKey.current = null;
    setCancelSelections(Object.fromEntries(cancellableItems.map((item) => [item.id, item.quantity - item.cancelledQuantity])));
  }

  async function submitItemCancellation() {
    if (!canMutate || !cancellationReason || selectedCancellationRows.length === 0 || pendingAction) return;
    if (cancellationReason === "OTHER" && cancellationDetail.trim().length < 2) return;
    const retryKey = cancellationRetryKey.current ?? crypto.randomUUID();
    cancellationRetryKey.current = retryKey;
    setPendingAction("cancel-items");
    setMessage("");

    try {
      const response = await fetch("/api/orders/items/cancel", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          tableSessionId,
          items: selectedCancellationRows.map(({ item, quantity }) => ({ orderItemId: item.id, quantity })),
          reasonCode: cancellationReason,
          reasonDetail: cancellationReason === "OTHER" ? cancellationDetail : null,
          idempotencyKey: retryKey,
        }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) {
        setMessage(result.error ?? "메뉴를 취소하지 못했습니다.");
        return;
      }
      cancellationRetryKey.current = null;
      setCancelSelections({});
      setCancellationReason("");
      setCancellationDetail("");
      setMessage("선택한 메뉴 수량을 취소했습니다.");
      router.refresh();
    } catch {
      setMessage("네트워크 연결을 확인한 뒤 같은 취소 요청을 다시 전송해 주세요.");
    } finally {
      setPendingAction(null);
    }
  }

  async function fulfill(line: ReturnType<typeof buildFulfillmentLines>[number]) {
    if (!canMutate || line.fulfilled >= line.required || pendingAction) return;
    const retryKey = fulfillmentRetryKeys.current.get(line.key) ?? crypto.randomUUID();
    fulfillmentRetryKeys.current.set(line.key, retryKey);
    setPendingAction(`fulfill:${line.key}`);
    setMessage("");

    try {
      const response = await fetch("/api/fulfillments", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          orderItemId: line.orderItemId,
          componentMenuItemId: line.componentMenuItemId,
          quantity: 1,
          idempotencyKey: retryKey,
        }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) {
        setMessage(result.error ?? "제공 처리를 저장하지 못했습니다.");
        return;
      }
      fulfillmentRetryKeys.current.delete(line.key);
      setMessage(`${line.label} 1개를 제공 처리했습니다.`);
      router.refresh();
    } catch {
      setMessage("네트워크 연결을 확인한 후 같은 제공 요청을 다시 전송해 주세요.");
    } finally {
      setPendingAction(null);
    }
  }

  return (
    <>
      <div className={styles.workspace}>
        <section className={styles.menuSection} aria-labelledby="menu-title">
          <div className={styles.sectionTitle}>
            <div>
              <p className={styles.eyebrow}>새 주문 · 추가 주문</p>
              <h2 id="menu-title">메뉴 선택</h2>
            </div>
            <label className={styles.searchLabel}>
              <span>메뉴 검색</span>
              <input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="메뉴명" />
            </label>
          </div>

          <div className={styles.categoryTabs} aria-label="메뉴 카테고리">
            {MENU_CATEGORIES.map((item) => (
              <button
                key={item}
                type="button"
                aria-pressed={category === item}
                onClick={() => setCategory(item)}
              >
                {CATEGORY_LABELS[item]}
              </button>
            ))}
          </div>

          <div className={styles.menuGrid}>
            {filteredMenus.map((menu) => (
              <MenuCard
                key={menu.id}
                menu={menu}
                quantity={cart[menu.id] ?? 0}
                disabled={!canMutate || pendingAction !== null}
                onChange={changeQuantity}
                showCoinEarn={tableKind !== "MEETING"}
                optionFields={<SetOptionFields
                  menu={menu} menuItems={menuItems} value={selections[menu.id]}
                  disabled={!canMutate || pendingAction !== null}
                  onChange={(options) => changeOptions(menu.id, options)}
                />}
              />
            ))}
          </div>
          {filteredMenus.length === 0 ? <p className={styles.emptyState}>검색 결과가 없습니다.</p> : null}
        </section>

        <aside className={styles.cart} aria-labelledby="cart-title">
          <h2 id="cart-title">장바구니 <span>{cartQuantity}</span></h2>
          {cartRows.length === 0 ? (
            <p className={styles.emptyState}>메뉴의 + 버튼을 눌러 추가하세요.</p>
          ) : (
            <ul className={styles.cartList}>
              {cartRows.map(({ menu, quantity, options }) => (
                <li key={menu.id}>
                  <span>{menu.name} × {quantity}<small>{optionSelectionComplete(menu.sku, options) ? (
                    options && "chickenFlavor" in options ? `치킨 맛: ${{ BASIC: "기본", SOY: "간장", SPICY: "양념" }[options.chickenFlavor]}` :
                    options && "dessertType" in options ? `${options.dessertType === "SORBET" ? "샤베트류" : "빙수류"}: ${menuItems.find((item) => item.id === options.dessertMenuItemId)?.name}` : null
                  ) : "필수 옵션을 선택하세요"}</small></span>
                  <strong>{formatWon(menu.price * quantity)}</strong>
                </li>
              ))}
            </ul>
          )}

          <dl className={styles.cartSummary}>
            <div><dt>주문 금액</dt><dd>{formatWon(cartTotal)}</dd></div>
            <div><dt>예상 적립 코인</dt><dd>{estimatedCoins}개</dd></div>
          </dl>
          {tableKind === "MEETING" ? <p className={styles.cartHint}>미팅 테이블은 코인을 적립하지 않습니다.</p> : null}

          <form onSubmit={submitOrder}>
            <label className={styles.notesLabel}>
              요청사항 선택
              <textarea
                value={notes}
                maxLength={500}
                onChange={(event) => {
                  orderRetryKey.current = null;
                  setNotes(event.target.value);
                }}
                placeholder="예: 덜 맵게 해주세요"
              />
            </label>
            <button
              className={styles.confirmButton}
              type="submit"
              disabled={!canMutate || cartRows.length === 0 || hasMissingOptions || pendingAction !== null}
            >
              {pendingAction === "place-order" ? "저장 중…" : hasMissingOptions ? "필수 옵션 선택 필요" : `${formatWon(cartTotal)} 주문 확정`}
            </button>
          </form>
        </aside>
      </div>

      {message ? <p className={styles.actionMessage} role="status">{message}</p> : null}

      <section className={styles.cancellationPanel} aria-labelledby="item-cancellation-title">
        <div className={styles.sectionTitle}>
          <div>
            <p className={styles.eyebrow}>실수 정정</p>
            <h2 id="item-cancellation-title">메뉴별 수량 취소</h2>
          </div>
          <span>{selectedCancellationRows.length}개 메뉴 선택</span>
        </div>
        <p className={styles.cancellationHint}>아직 제공되지 않은 유료 메뉴만 직원이 취소할 수 있습니다. 제공·코인·혜택 이력이 있거나 결제 대기/완료 상태면 관리자 정정이 필요합니다.</p>
        <div className={styles.cancellationToolbar}>
          <button type="button" onClick={selectAllCancellableItems} disabled={!canMutate || cancellableItems.length === 0 || pendingAction !== null}>취소 가능 전체 선택</button>
          <button type="button" onClick={() => { cancellationRetryKey.current = null; setCancelSelections({}); }} disabled={selectedCancellationRows.length === 0 || pendingAction !== null}>선택 해제</button>
        </div>
        {selectedCancellationRows.length > 0 ? (
          <ul className={styles.cancellationSelectionList}>
            {selectedCancellationRows.map(({ item, quantity }) => (
              <li key={item.id}><span>{item.name} × {quantity}</span><strong>-{formatWon(item.unitPrice * quantity)}</strong></li>
            ))}
          </ul>
        ) : <p className={styles.emptyState}>아래 주문 내역에서 취소할 메뉴를 선택하세요.</p>}
        <div className={styles.cancellationForm}>
          <label>
            취소 사유
            <select value={cancellationReason} required onChange={(event) => { cancellationRetryKey.current = null; setCancellationReason(event.target.value as CancellationReasonCode | ""); if (event.target.value !== "OTHER") setCancellationDetail(""); }}>
              <option value="">사유 선택</option>
              {Object.entries(CANCELLATION_REASON_LABELS).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
            </select>
          </label>
          {cancellationReason === "OTHER" ? <label>기타 상세 사유<input value={cancellationDetail} minLength={2} maxLength={200} onChange={(event) => { cancellationRetryKey.current = null; setCancellationDetail(event.target.value); }} placeholder="2자 이상 입력" /></label> : null}
          <div className={styles.cancellationConfirm}>
            <span>취소 후 차감 금액 <strong>{formatWon(cancellationAmount)}</strong></span>
            <button type="button" onClick={submitItemCancellation} disabled={!canMutate || selectedCancellationRows.length === 0 || !cancellationReason || (cancellationReason === "OTHER" && cancellationDetail.trim().length < 2) || pendingAction !== null}>
              {pendingAction === "cancel-items" ? "취소 처리 중…" : "선택 메뉴 취소"}
            </button>
          </div>
        </div>
      </section>

      <section className={styles.history} aria-labelledby="history-title">
        <div className={styles.sectionTitle}>
          <div>
            <p className={styles.eyebrow}>현재 이용 회차</p>
            <h2 id="history-title">주문 및 제공 현황</h2>
          </div>
          <span>{orders.length}건</span>
        </div>

        {orders.length === 0 ? (
          <p className={styles.emptyState}>아직 확정된 주문이 없습니다.</p>
        ) : (
          <div className={styles.orderList}>
            {orders.map((order) => {
              const fulfillmentLines = buildFulfillmentLines(order, menuItems);
              return (
                <article
                  className={`${styles.orderCard} ${order.status === "CANCELLED" ? styles.cancelledOrder : ""}`}
                  key={order.id}
                >
                  <header>
                    <div>
                      <strong>{formatOrderTime(order.createdAt)} 주문</strong>
                      <span>{order.status === "CONFIRMED" ? "확정" : "취소됨"}</span>
                    </div>
                    <b>{orderTotalLabel(order)}</b>
                  </header>
                  <ul className={styles.orderItems}>
                    {order.items.map((item) => {
                      const activeQuantity = item.quantity - item.cancelledQuantity;
                      const selectedQuantity = cancelSelections[item.id] ?? 0;
                      const canCancelItem = canMutate && cancellableItemById.has(item.id);
                      return (
                        <li key={item.id} className={styles.orderItemRow}>
                          <label className={styles.cancelItemChoice}>
                            <input
                              type="checkbox"
                              checked={selectedQuantity > 0}
                              disabled={!canCancelItem || pendingAction !== null}
                              onChange={(event) => setCancellationQuantity(item.id, event.target.checked ? activeQuantity : 0)}
                            />
                            <span>
                              {item.name} × {activeQuantity}
                              {item.cancelledQuantity > 0 ? <small>원본 {item.quantity}개 중 {item.cancelledQuantity}개 취소됨</small> : null}
                              {optionSnapshotLabel(item.optionSnapshot) ? <small>{optionSnapshotLabel(item.optionSnapshot)}</small> : null}
                              {!canCancelItem && order.status === "CONFIRMED" && activeQuantity > 0 ? <small>제공·코인·혜택/포함 메뉴는 직원 취소 불가</small> : null}
                            </span>
                          </label>
                          <div className={styles.orderItemAmount}>
                            <strong>{item.itemType === "MEETING_INCLUDED" ? "입장료 포함" : formatWon(item.unitPrice * activeQuantity)}</strong>
                            {selectedQuantity > 0 ? (
                              <label>
                                취소 수량
                                <select value={selectedQuantity} onChange={(event) => setCancellationQuantity(item.id, Number(event.target.value))}>
                                  {Array.from({ length: activeQuantity }, (_, index) => index + 1).map((quantity) => <option key={quantity} value={quantity}>{quantity}</option>)}
                                </select>
                              </label>
                            ) : null}
                          </div>
                        </li>
                      );
                    })}
                  </ul>
                  {order.notes ? <p className={styles.orderNotes}>요청: {order.notes}</p> : null}
                  {order.status === "CANCELLED" ? (
                    <p className={styles.cancelReason}>취소 사유: {order.cancellationReason}</p>
                  ) : (
                    <>
                      <div className={styles.fulfillmentList}>
                        {fulfillmentLines.map((line) => {
                          const complete = line.fulfilled >= line.required;
                          return (
                            <div key={line.key}>
                              <span>
                                {line.label}
                                <small>{line.fulfilled}/{line.required} 제공</small>
                              </span>
                              <button
                                type="button"
                                onClick={() => fulfill(line)}
                                disabled={!canMutate || complete || pendingAction !== null}
                              >
                                {complete ? "제공 완료" : "1개 제공"}
                              </button>
                            </div>
                          );
                        })}
                      </div>
                    </>
                  )}
                </article>
              );
            })}
          </div>
        )}
      </section>

      {cancellations.length > 0 ? (
        <section className={styles.cancellationHistory} aria-labelledby="cancellation-history-title">
          <div className={styles.sectionTitle}><div><p className={styles.eyebrow}>감사 이력</p><h2 id="cancellation-history-title">메뉴 취소 기록</h2></div><span>{cancellations.length}건</span></div>
          <ul>
            {cancellations.map((record) => (
              <li key={record.id}>
                <strong>{CANCELLATION_REASON_LABELS[record.reasonCode as CancellationReasonCode] ?? record.reasonCode}</strong>
                <span>{record.items.map((item) => `${itemNameById.get(item.orderItemId) ?? "메뉴"} × ${item.quantity}`).join(", ")}</span>
                <small>{record.cancelledBy} · {formatOrderTime(record.createdAt)}{record.reasonDetail ? ` · ${record.reasonDetail}` : ""}</small>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </>
  );
}
