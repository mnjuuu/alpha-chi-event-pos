"use client";

import { useEffect, useRef, useState, type FormEvent, type ReactNode } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import {
  CATEGORY_LABELS,
  MENU_CATEGORIES,
  buildFulfillmentLines,
  cancellableItemQuantity,
  formatOrderTime,
  orderTotalLabel,
  type MenuCategoryFilter,
  type CoinTransactionRecord,
  type MenuItem,
  type OrderItemCancellationRecord,
  type OrderRecord,
} from "@/lib/orders/model";
import type { CancellationReasonCode } from "@/lib/orders/input";
import { formatWon, type TableKind } from "@/lib/tables/model";
import { cartLineKey, missingOptionStep, optionSelectionComplete, optionSnapshotLabel, requiresOptions, type SetMenuOptions } from "@/lib/orders/options";
import { SetOptionFields } from "./set-option-fields";
import { CoinPanel } from "./coin-panel";
import styles from "./order.module.css";

/** One cart line per menu + option choice; equal choices merge their quantity. */
type CartLine = { key: string; menuId: string; options?: SetMenuOptions; quantity: number };

type WorkspaceProps = {
  tableSessionId: string;
  tableKind: TableKind;
  canMutate: boolean;
  menuItems: MenuItem[];
  orders: OrderRecord[];
  cancellations: OrderItemCancellationRecord[];
  coinBalance: number;
  coinTransactions: CoinTransactionRecord[];
};

type WorkspaceTab = "MENU" | "CART" | "STATUS" | "FULFILLMENT" | "COINS";

const WORKSPACE_TABS: { value: WorkspaceTab; label: string }[] = [
  { value: "MENU", label: "메뉴 선택" },
  { value: "CART", label: "장바구니" },
  { value: "STATUS", label: "취소·현황" },
  { value: "FULFILLMENT", label: "제공 처리" },
  { value: "COINS", label: "코인 원장" },
];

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
  inCart: number;
  draftQuantity: number;
  disabled: boolean;
  onDraftChange: (menuId: string, delta: number) => void;
  onAdd: (menuId: string) => void;
  showCoinEarn: boolean;
  optionFields: ReactNode;
};

function MenuCard({ menu, inCart, draftQuantity, disabled, onDraftChange, onAdd, showCoinEarn, optionFields }: MenuCardProps) {
  return (
    <article className={`${styles.menuCard} ${inCart > 0 ? styles.selectedMenu : ""}`}>
      <div>
        <span className={styles.categoryPill}>{CATEGORY_LABELS[menu.category]}</span>
        <h3>{menu.name}</h3>
        {menu.components.length > 0 ? (
          <p className={styles.components}>
            {menu.components.map((component) => component.name).join(" + ")}
          </p>
        ) : null}
        <strong>{formatWon(menu.price)}</strong>
        {showCoinEarn && menu.coinEarnPerUnit > 0 ? <small>적립 +{menu.coinEarnPerUnit}</small> : null}
        {inCart > 0 ? <small className={styles.inCartBadge}>장바구니 {inCart}개</small> : null}
      </div>
      {requiresOptions(menu.sku) ? optionFields : null}
      <div className={styles.addRow}>
        <div className={styles.quantityControl} aria-label={`${menu.name} 담을 수량`}>
          <button type="button" aria-label={`${menu.name} 담을 수량 줄이기`} onClick={() => onDraftChange(menu.id, -1)} disabled={disabled || draftQuantity <= 1}>−</button>
          <output aria-live="polite">{draftQuantity}</output>
          <button type="button" aria-label={`${menu.name} 담을 수량 늘리기`} onClick={() => onDraftChange(menu.id, 1)} disabled={disabled || draftQuantity >= 99}>+</button>
        </div>
        <button type="button" className={styles.addButton} aria-label={`${menu.name} 담기`} onClick={() => onAdd(menu.id)} disabled={disabled}>담기</button>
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
  coinBalance,
  coinTransactions,
}: WorkspaceProps) {
  const router = useRouter();
  const [category, setCategory] = useState<MenuCategoryFilter>("ALL");
  const [query, setQuery] = useState("");
  const [cartLines, setCartLines] = useState<CartLine[]>([]);
  // Per-card draft (options + quantity) before "담기"; reset after each add.
  const [selections, setSelections] = useState<Record<string, SetMenuOptions>>({});
  const [draftQuantities, setDraftQuantities] = useState<Record<string, number>>({});
  const [notes, setNotes] = useState("");
  const [pendingAction, setPendingAction] = useState<string | null>(null);
  const [message, setMessage] = useState("");
  const [toast, setToast] = useState("");
  const [optionErrors, setOptionErrors] = useState<Record<string, boolean>>({});
  const [orderCompleted, setOrderCompleted] = useState(false);
  const [activeTab, setActiveTab] = useState<WorkspaceTab>("MENU");
  // Menu scroll position, kept while staff look at another tab (e.g. the cart).
  const menuScrollY = useRef(0);
  const [cancelSelections, setCancelSelections] = useState<Record<string, number>>({});
  const [cancellationReason, setCancellationReason] = useState<CancellationReasonCode | "">("");
  const [cancellationDetail, setCancellationDetail] = useState("");
  const [fulfillmentSelections, setFulfillmentSelections] = useState<Record<string, number>>({});
  const orderRetryKey = useRef<string | null>(null);
  const cancellationRetryKey = useRef<string | null>(null);
  const fulfillmentRetryKeys = useRef(new Map<string, string>());
  const menuById = new Map(menuItems.map((menu) => [menu.id, menu]));

  useEffect(() => {
    if (activeTab !== "MENU") return;
    const frame = window.requestAnimationFrame(() => window.scrollTo(0, menuScrollY.current));
    return () => window.cancelAnimationFrame(frame);
  }, [activeTab]);

  function goToTab(tab: WorkspaceTab) {
    if (activeTab === "MENU") menuScrollY.current = window.scrollY;
    setActiveTab(tab);
    if (tab !== "MENU") window.scrollTo(0, 0);
  }

  useEffect(() => {
    if (!toast) return;
    const timer = window.setTimeout(() => setToast(""), 2_000);
    return () => window.clearTimeout(timer);
  }, [toast]);

  const normalizedQuery = query.trim().toLocaleLowerCase("ko-KR");
  const filteredMenus = menuItems.filter(
    (menu) =>
      (category === "ALL" || menu.category === category) &&
      (!normalizedQuery || menu.name.toLocaleLowerCase("ko-KR").includes(normalizedQuery)),
  );
  const cartRows = cartLines.flatMap((line) => {
    const menu = menuById.get(line.menuId);
    return menu ? [{ ...line, menu }] : [];
  });
  const inCartByMenu = new Map<string, number>();
  for (const row of cartRows) inCartByMenu.set(row.menuId, (inCartByMenu.get(row.menuId) ?? 0) + row.quantity);
  const cartQuantity = cartRows.reduce((sum, row) => sum + row.quantity, 0);
  const cartTotal = cartRows.reduce((sum, row) => sum + row.menu.price * row.quantity, 0);
  const estimatedCoins =
    tableKind === "MEETING"
      ? 0
      : cartRows.reduce((sum, row) => sum + row.menu.coinEarnPerUnit * row.quantity, 0);
  const hasMissingOptions = cartRows.some(({ menu, options }) => !optionSelectionComplete(menu.sku, options));
  const cancellableItems = orders.flatMap((order) => order.status === "CONFIRMED" ? order.items.filter((item) =>
    item.itemType === "PAID" && cancellableItemQuantity(item, menuById.get(item.menuItemId)) > 0,
  ) : []);
  const cancellableItemById = new Map(cancellableItems.map((item) => [item.id, item]));
  const selectedCancellationRows = Object.entries(cancelSelections).flatMap(([orderItemId, quantity]) => {
    const item = cancellableItemById.get(orderItemId);
    return item && quantity > 0 ? [{ item, quantity }] : [];
  });
  const cancellationAmount = selectedCancellationRows.reduce((sum, row) => sum + row.item.unitPrice * row.quantity, 0);
  const itemNameById = new Map(orders.flatMap((order) => order.items.map((item) => [item.id, item.name] as const)));

  function changeDraftQuantity(menuId: string, delta: number) {
    setDraftQuantities((current) => ({ ...current, [menuId]: Math.max(1, Math.min(99, (current[menuId] ?? 1) + delta)) }));
  }

  function addToCart(menuId: string) {
    const menu = menuById.get(menuId);
    if (!menu) return;
    const options = selections[menuId];
    if (!optionSelectionComplete(menu.sku, options)) {
      // Required options first: nothing is added and the missing step is highlighted.
      setOptionErrors((current) => ({ ...current, [menuId]: true }));
      return;
    }
    const quantity = draftQuantities[menuId] ?? 1;
    const key = cartLineKey(menuId, options);
    orderRetryKey.current = null;
    setOrderCompleted(false);
    setCartLines((current) => {
      const existing = current.find((line) => line.key === key);
      if (existing) return current.map((line) => line.key === key ? { ...line, quantity: Math.min(99, line.quantity + quantity) } : line);
      return [...current, { key, menuId, options, quantity }];
    });
    // Stay on the menu with a fresh card so another option can be added right away.
    setSelections(({ [menuId]: _used, ...rest }) => rest);
    setDraftQuantities(({ [menuId]: _used, ...rest }) => rest);
    setOptionErrors(({ [menuId]: _cleared, ...rest }) => rest);
    setToast("장바구니에 담겼어요");
  }

  function changeCartLine(key: string, delta: number) {
    orderRetryKey.current = null;
    setCartLines((current) => current.flatMap((line) => {
      if (line.key !== key) return [line];
      const quantity = Math.max(0, Math.min(99, line.quantity + delta));
      return quantity > 0 ? [{ ...line, quantity }] : [];
    }));
  }

  function optionLabel(options: SetMenuOptions | undefined): string | null {
    if (!options) return null;
    if ("chickenFlavor" in options) return `치킨 맛: ${({ BASIC: "기본", SOY: "간장", SPICY: "양념" } as const)[options.chickenFlavor]}`;
    const dessert = options.dessertMenuItemId ? menuById.get(options.dessertMenuItemId)?.name : undefined;
    return `${options.dessertType === "SORBET" ? "샤베트류" : "빙수류"}${dessert ? `: ${dessert}` : ""}`;
  }

  function changeOptions(menuId: string, options: SetMenuOptions) {
    setSelections((current) => ({ ...current, [menuId]: options }));
    const menu = menuById.get(menuId);
    if (menu && optionSelectionComplete(menu.sku, options)) {
      setOptionErrors(({ [menuId]: _cleared, ...rest }) => rest);
    }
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
          items: cartRows.map(({ menuId, quantity, options }) => ({ menuItemId: menuId, quantity, options })),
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
      setCartLines([]);
      setSelections({});
      setDraftQuantities({});
      setNotes("");
      setOptionErrors({});
      setOrderCompleted(true);
      setToast(estimatedCoins > 0 ? `주문이 완료되었습니다. 코인 ${estimatedCoins}개 적립` : "주문이 완료되었습니다.");
      goToTab("STATUS");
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
    const maximum = cancellableItemQuantity(item, menuById.get(item.menuItemId));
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
    setCancelSelections(Object.fromEntries(cancellableItems.map((item) => [item.id, cancellableItemQuantity(item, menuById.get(item.menuItemId))])));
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

  async function fulfill(line: ReturnType<typeof buildFulfillmentLines>[number], quantity: number) {
    if (!canMutate || line.fulfilled >= line.required || quantity < 1 || pendingAction) return;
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
          quantity,
          idempotencyKey: retryKey,
        }),
      });
      const result = (await response.json()) as { error?: string };
      if (!response.ok) {
        setMessage(result.error ?? "제공 처리를 저장하지 못했습니다.");
        return;
      }
      fulfillmentRetryKeys.current.delete(line.key);
      setMessage(`${line.label} ${quantity}개를 제공 처리했습니다.`);
    } catch {
      setMessage("네트워크 연결을 확인한 후 같은 제공 요청을 다시 전송해 주세요.");
    } finally {
      setPendingAction(null);
    }
  }

  const fulfillmentLines = orders.flatMap((order) => order.status === "CONFIRMED" ? buildFulfillmentLines(order, menuItems) : [])
    .filter((line) => line.fulfilled < line.required);
  const fulfillmentLineByKey = new Map(fulfillmentLines.map((line) => [line.key, line]));
  const selectedFulfillmentLines = Object.entries(fulfillmentSelections).flatMap(([key, quantity]) => {
    const line = fulfillmentLineByKey.get(key);
    return line && quantity > 0 ? [{ line, quantity }] : [];
  });

  function setFulfillmentQuantity(key: string, quantity: number) {
    const line = fulfillmentLineByKey.get(key);
    if (!line) return;
    const maximum = line.required - line.fulfilled;
    setFulfillmentSelections((current) => {
      if (quantity < 1) {
        const { [key]: _removed, ...remaining } = current;
        return remaining;
      }
      return { ...current, [key]: Math.min(maximum, quantity) };
    });
  }

  async function submitFulfillments() {
    if (!canMutate || selectedFulfillmentLines.length === 0 || pendingAction) return;
    setMessage("");
    try {
      for (const { line, quantity } of selectedFulfillmentLines) {
        await fulfill(line, quantity);
      }
      setFulfillmentSelections({});
      setMessage("선택한 메뉴를 제공 완료 처리했습니다.");
      router.refresh();
    } catch {
      setMessage("일부 제공 처리를 완료하지 못했습니다. 새로고침 후 다시 확인해 주세요.");
      router.refresh();
    }
  }

  return (
    <>
      <nav className={styles.workspaceTabs} aria-label="주문 작업 탭">
        {WORKSPACE_TABS.map((tab) => (
          <button key={tab.value} type="button" aria-selected={activeTab === tab.value} role="tab" onClick={() => goToTab(tab.value)}>
            {tab.label}{tab.value === "CART" && cartQuantity > 0 ? ` ${cartQuantity}` : ""}
          </button>
        ))}
      </nav>

      {activeTab === "MENU" ? (
        <section className={styles.menuSection} aria-labelledby="menu-title">
          <div className={styles.sectionTitle}><div><p className={styles.eyebrow}>새 주문 · 추가 주문</p><h2 id="menu-title">메뉴 선택</h2></div>
            <label className={styles.searchLabel}><span>메뉴 검색</span><input value={query} onChange={(event) => setQuery(event.target.value)} placeholder="메뉴명" /></label>
          </div>
          <div className={styles.categoryTabs} aria-label="메뉴 카테고리">
            {MENU_CATEGORIES.map((item) => <button key={item} type="button" aria-pressed={category === item} onClick={() => setCategory(item)}>{CATEGORY_LABELS[item]}</button>)}
          </div>
          <div className={styles.menuGrid}>
            {filteredMenus.map((menu) => <MenuCard key={menu.id} menu={menu} inCart={inCartByMenu.get(menu.id) ?? 0} draftQuantity={draftQuantities[menu.id] ?? 1} disabled={!canMutate || pendingAction !== null} onDraftChange={changeDraftQuantity} onAdd={addToCart} showCoinEarn={tableKind !== "MEETING"} optionFields={<SetOptionFields menu={menu} menuItems={menuItems} value={selections[menu.id]} disabled={!canMutate || pendingAction !== null} onChange={(options) => changeOptions(menu.id, options)} missingStep={optionErrors[menu.id] ? missingOptionStep(menu.sku, selections[menu.id]) : null} />} />)}
          </div>
          {filteredMenus.length === 0 ? <p className={styles.emptyState}>검색 결과가 없습니다.</p> : null}
          <div className={styles.cartDock}>
            <button className={styles.cartShortcut} type="button" onClick={() => goToTab("CART")}>
              <span>장바구니 확인</span>
              <span>{cartQuantity}개 · {formatWon(cartTotal)}</span>
            </button>
          </div>
        </section>
      ) : null}

      {activeTab === "CART" ? (
        <section className={styles.cart} aria-labelledby="cart-title">
          <button type="button" className={styles.backToMenu} onClick={() => goToTab("MENU")} aria-label="메뉴 화면으로 돌아가기">← 메뉴 더 담기</button>
          <h2 id="cart-title">장바구니 <span>{cartQuantity}</span></h2>
          {cartRows.length === 0 ? <p className={styles.emptyState}>메뉴 선택 탭에서 메뉴를 추가하세요.</p> : <ul className={styles.cartList}>{cartRows.map(({ key, menu, quantity, options }) => (
            <li key={key}><span><strong>{menu.name}</strong>{optionLabel(options) ? <small>{optionLabel(options)}</small> : null}</span>
              <div className={styles.cartRowActions}><div className={styles.quantityControl}><button type="button" aria-label={`${menu.name} ${optionLabel(options) ?? ""} 1개 빼기`} onClick={() => changeCartLine(key, -1)}>−</button><output>{quantity}</output><button type="button" aria-label={`${menu.name} ${optionLabel(options) ?? ""} 1개 더하기`} onClick={() => changeCartLine(key, 1)}>+</button></div><strong>{formatWon(menu.price * quantity)}</strong></div>
            </li>))}</ul>}
          <dl className={styles.cartSummary}><div><dt>총 주문 금액</dt><dd>{formatWon(cartTotal)}</dd></div><div><dt>이번 주문 적립</dt><dd>{estimatedCoins}개</dd></div></dl>
          <form onSubmit={submitOrder}><label className={styles.notesLabel}>요청사항<textarea value={notes} maxLength={500} onChange={(event) => { orderRetryKey.current = null; setNotes(event.target.value); }} placeholder="예: 덜 맵게 해주세요" /></label>
            <button className={styles.confirmButton} type="submit" disabled={!canMutate || cartRows.length === 0 || hasMissingOptions || pendingAction !== null}>{pendingAction === "place-order" ? "저장 중…" : hasMissingOptions ? "필수 옵션 선택 필요" : `${formatWon(cartTotal)} 주문 확정`}</button>
          </form>
        </section>
      ) : null}

      {message ? <p className={styles.actionMessage} role="status">{message}</p> : null}

      {activeTab === "STATUS" ? <>
        {orderCompleted ? <section className={styles.orderComplete} aria-live="polite">
          <div><strong>주문이 완료되었습니다</strong><span>장바구니는 비워졌습니다.</span></div>
          <div className={styles.orderCompleteActions}>
            <Link href="/tables" className={styles.homeButton} onClick={() => { setCartLines([]); setSelections({}); setDraftQuantities({}); setNotes(""); }}>홈으로</Link>
            <button type="button" onClick={() => { setOrderCompleted(false); goToTab("MENU"); }}>추가 주문</button>
          </div>
        </section> : null}
        <section className={styles.cancellationPanel} aria-labelledby="history-title">
          <div className={styles.sectionTitle}><div><p className={styles.eyebrow}>현재 이용 회차</p><h2 id="history-title">주문 취소 및 현황</h2></div><span>{orders.length}건</span></div>
          <p className={styles.cancellationHint}>체크한 메뉴의 미제공 수량만 취소할 수 있습니다. 제공된 수량과 취소 이력은 보존됩니다.</p>
          <div className={styles.orderList}>{orders.map((order) => <article className={`${styles.orderCard} ${order.status === "CANCELLED" ? styles.cancelledOrder : ""}`} key={order.id}>
            <header><div><strong>{formatOrderTime(order.createdAt)} 주문</strong><span>{order.status === "CONFIRMED" ? "확정" : "취소됨"}</span></div><b>{orderTotalLabel(order)}</b></header>
            <ul className={styles.orderItems}>{order.items.map((item) => { const activeQuantity = item.quantity - item.cancelledQuantity; const maximum = cancellableItemQuantity(item, menuById.get(item.menuItemId)); const selectedQuantity = cancelSelections[item.id] ?? 0; return <li key={item.id} className={styles.orderItemRow}>
              <label className={styles.cancelItemChoice}><input type="checkbox" checked={selectedQuantity > 0} disabled={!canMutate || maximum < 1 || pendingAction !== null} onChange={(event) => setCancellationQuantity(item.id, event.target.checked ? maximum : 0)} /><span>{item.name} · 주문 {activeQuantity} / 제공 {item.quantity - item.cancelledQuantity - maximum}<small>{item.cancelledQuantity > 0 ? `${item.cancelledQuantity}개 취소됨` : optionSnapshotLabel(item.optionSnapshot)}</small></span></label>
              <div className={styles.orderItemAmount}><strong>{formatWon(item.unitPrice * activeQuantity)}</strong>{selectedQuantity > 0 ? <label>취소 수량<select value={selectedQuantity} onChange={(event) => setCancellationQuantity(item.id, Number(event.target.value))}>{Array.from({ length: maximum }, (_, index) => index + 1).map((quantity) => <option key={quantity}>{quantity}</option>)}</select></label> : null}</div>
            </li>; })}</ul>{order.notes ? <p className={styles.orderNotes}>요청: {order.notes}</p> : null}
          </article>)}</div>
          <div className={styles.cancellationToolbar}><button type="button" onClick={selectAllCancellableItems} disabled={!canMutate || cancellableItems.length === 0}>취소 가능 전체 선택</button><button type="button" onClick={() => setCancelSelections({})}>선택 해제</button></div>
          <div className={styles.cancellationForm}><label>취소 사유<select value={cancellationReason} onChange={(event) => { setCancellationReason(event.target.value as CancellationReasonCode | ""); if (event.target.value !== "OTHER") setCancellationDetail(""); }}><option value="">사유 선택</option>{Object.entries(CANCELLATION_REASON_LABELS).map(([value, label]) => <option key={value} value={value}>{label}</option>)}</select></label>{cancellationReason === "OTHER" ? <label>상세 사유<input value={cancellationDetail} onChange={(event) => setCancellationDetail(event.target.value)} /></label> : null}<div className={styles.cancellationConfirm}><span>취소 금액 <strong>{formatWon(cancellationAmount)}</strong></span><button type="button" onClick={submitItemCancellation} disabled={!canMutate || selectedCancellationRows.length === 0 || !cancellationReason || pendingAction !== null}>선택 메뉴 일괄 취소</button></div></div>
        </section>
        {cancellations.length > 0 ? <section className={styles.cancellationHistory}><div className={styles.sectionTitle}><div><p className={styles.eyebrow}>감사 이력</p><h2>메뉴 취소 기록</h2></div><span>{cancellations.length}건</span></div><ul>{cancellations.map((record) => <li key={record.id}><strong>{CANCELLATION_REASON_LABELS[record.reasonCode as CancellationReasonCode] ?? record.reasonCode}</strong><span>{record.items.map((item) => `${itemNameById.get(item.orderItemId) ?? "메뉴"} × ${item.quantity}`).join(", ")}</span><small>{record.cancelledBy} · {formatOrderTime(record.createdAt)}</small></li>)}</ul></section> : null}
      </> : null}

      {activeTab === "FULFILLMENT" ? <section className={styles.history} aria-labelledby="fulfillment-title"><div className={styles.sectionTitle}><div><p className={styles.eyebrow}>서빙 완료 후 처리</p><h2 id="fulfillment-title">제공 처리</h2></div><span>{fulfillmentLines.length}개</span></div>
        {fulfillmentLines.length === 0 ? <p className={styles.emptyState}>모든 주문 메뉴가 제공 완료되었습니다.</p> : <div className={styles.fulfillmentBatch}>{fulfillmentLines.map((line) => { const remaining = line.required - line.fulfilled; const selected = fulfillmentSelections[line.key] ?? 0; return <label key={line.key}><input type="checkbox" checked={selected > 0} onChange={(event) => setFulfillmentQuantity(line.key, event.target.checked ? remaining : 0)} /><span><strong>{line.label}</strong><small>주문 {line.required} · 제공 {line.fulfilled} · 남음 {remaining}</small></span>{selected > 0 ? <select value={selected} onChange={(event) => setFulfillmentQuantity(line.key, Number(event.target.value))}>{Array.from({ length: remaining }, (_, index) => index + 1).map((quantity) => <option key={quantity}>{quantity}</option>)}</select> : null}</label>; })}</div>}
        <button className={styles.fulfillConfirm} type="button" onClick={submitFulfillments} disabled={!canMutate || selectedFulfillmentLines.length === 0 || pendingAction !== null}>선택 메뉴 제공 완료</button>
      </section> : null}

      {activeTab === "COINS" && tableKind === "GENERAL" ? <CoinPanel tableSessionId={tableSessionId} canMutate={canMutate} menuItems={menuItems} orders={orders} coinBalance={coinBalance} coinTransactions={coinTransactions} /> : null}
      {activeTab === "COINS" && tableKind === "MEETING" ? <section className={styles.history}><p className={styles.emptyState}>미팅 테이블은 코인 기능을 사용하지 않습니다.</p></section> : null}
      {toast ? <div className={styles.orderToast} role="status" aria-live="polite">{toast}</div> : null}
    </>
  );
}
