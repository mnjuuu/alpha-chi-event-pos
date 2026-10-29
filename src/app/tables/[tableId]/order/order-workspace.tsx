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
  type OrderRecord,
} from "@/lib/orders/model";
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
}: WorkspaceProps) {
  const router = useRouter();
  const [category, setCategory] = useState<MenuCategoryFilter>("ALL");
  const [query, setQuery] = useState("");
  const [cart, setCart] = useState<Cart>({});
  const [selections, setSelections] = useState<Record<string, SetMenuOptions>>({});
  const [notes, setNotes] = useState("");
  const [pendingAction, setPendingAction] = useState<string | null>(null);
  const [message, setMessage] = useState("");
  const [cancelReasons, setCancelReasons] = useState<Record<string, string>>({});
  const orderRetryKey = useRef<string | null>(null);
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

  async function cancelExistingOrder(orderId: string) {
    const reason = cancelReasons[orderId]?.trim();
    if (!canMutate || !reason || reason.length < 2 || pendingAction) return;
    setPendingAction(`cancel:${orderId}`);
    setMessage("");

    try {
      const response = await fetch(`/api/orders/${orderId}/cancel`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ reason }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) {
        setMessage(result.error ?? "주문을 취소하지 못했습니다.");
        return;
      }
      setMessage("주문이 취소되었습니다.");
      router.refresh();
    } catch {
      setMessage("네트워크 연결을 확인해 주세요.");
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
              const hasFulfillment = fulfillmentLines.some((line) => line.fulfilled > 0);
              const isMeetingIncluded = order.items.some((item) => item.itemType === "MEETING_INCLUDED");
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
                    {order.items.map((item) => (
                      <li key={item.id}>
                        <span>{item.name} × {item.quantity}{optionSnapshotLabel(item.optionSnapshot) ? <small>{optionSnapshotLabel(item.optionSnapshot)}</small> : null}</span>
                        <strong>{item.itemType === "MEETING_INCLUDED" ? "입장료 포함" : formatWon(item.unitPrice * item.quantity)}</strong>
                      </li>
                    ))}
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
                      <div className={styles.cancelBox}>
                        {isMeetingIncluded ? (
                          <p>사전 확정된 미팅 기본 메뉴는 주문 취소 대상이 아닙니다.</p>
                        ) : hasFulfillment ? (
                          <p>제공 이력이 있는 주문은 정책 확정 전까지 취소를 차단합니다.</p>
                        ) : (
                          <>
                            <label>
                              취소 사유
                              <input
                                value={cancelReasons[order.id] ?? ""}
                                maxLength={200}
                                onChange={(event) =>
                                  setCancelReasons((current) => ({ ...current, [order.id]: event.target.value }))
                                }
                                placeholder="예: 손님 요청"
                              />
                            </label>
                            <button
                              type="button"
                              onClick={() => cancelExistingOrder(order.id)}
                              disabled={
                                !canMutate ||
                                (cancelReasons[order.id]?.trim().length ?? 0) < 2 ||
                                pendingAction !== null
                              }
                            >
                              {pendingAction === `cancel:${order.id}` ? "취소 중…" : "주문 취소"}
                            </button>
                          </>
                        )}
                      </div>
                    </>
                  )}
                </article>
              );
            })}
          </div>
        )}
      </section>
    </>
  );
}
