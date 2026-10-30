"use client";

import { useRef, useState } from "react";
import { useRouter } from "next/navigation";
import type { CheckoutData } from "@/lib/checkout/data";
import { formatWon } from "@/lib/tables/model";
import styles from "./checkout.module.css";

const CANCEL_REASONS = {
  CUSTOMER_REQUEST: "고객 요청",
  WRONG_MENU: "메뉴 잘못 입력",
  ACCIDENTAL_ADD: "실수로 추가",
  DUPLICATE_ORDER: "중복 주문",
  SOLD_OUT: "품절·제공 불가",
} as const;

type PostResult = {
  error?: string;
  benefit?: { coin_reclaim_warning?: number };
  cancellation?: { session_status?: string; revoked_benefits?: number };
};

export function CheckoutWorkspace({
  tableCode, tableSessionId, data,
}: { tableCode: string; tableSessionId: string; data: CheckoutData }) {
  const router = useRouter();
  const [pending, setPending] = useState<string | null>(null);
  const [message, setMessage] = useState("");
  const [reopenReason, setReopenReason] = useState("");
  const [confirmed, setConfirmed] = useState(false);
  const [physicalCoinsReclaimed, setPhysicalCoinsReclaimed] = useState(false);
  const percentBenefitKey = useRef(crypto.randomUUID());
  const liquorBenefitKey = useRef(crypto.randomUUID());
  const jackpotKey = useRef(crypto.randomUUID());
  const [cancelReason, setCancelReason] = useState<keyof typeof CANCEL_REASONS>("CUSTOMER_REQUEST");
  const jackpotActive = data.jackpotAmount > 0;
  const liquorServiceActive = data.activeBenefit?.type === "MEMBER_DRINK_SERVICE";
  const reclaimKey = useRef(crypto.randomUUID());
  const paymentKey = useRef(crypto.randomUUID());
  const reclaimOutstanding = Boolean(
    data.tableKind === "GENERAL" &&
    data.activeBenefit?.type === "MEMBER_DRINK_SERVICE"
    && data.activeBenefit.coinReclaimRequired > data.activeBenefit.coinReclaimCompleted,
  );

  async function post(path: string, body: Record<string, unknown>, action: string) {
    if (pending) return null;
    setPending(action); setMessage("");
    try {
      const response = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      const result = (await response.json()) as PostResult;
      if (!response.ok) { setMessage(result.error ?? "처리하지 못했습니다."); return null; }
      return result;
    } catch { setMessage("네트워크 연결을 확인한 뒤 같은 요청을 다시 시도해 주세요."); return null; }
    finally { setPending(null); }
  }

  async function applyPercentBenefit() {
    const result = await post("/api/benefits/member-percent", {
      tableSessionId, idempotencyKey: percentBenefitKey.current,
    }, "percent-benefit");
    if (!result) return;
    setMessage("10% 회원 할인이 적용되었습니다.");
    router.refresh();
  }

  async function applyLiquorBenefit() {
    const result = await post("/api/benefits/member-liquor", {
      tableSessionId, idempotencyKey: liquorBenefitKey.current,
    }, "liquor-benefit");
    if (!result) return;
    const warning = result.benefit?.coin_reclaim_warning ?? 0;
    setMessage(warning > 0 ? `혜택이 적용되었습니다. 이미 지급된 실물 코인 ${warning}개는 회수가 필요합니다.` : "회원 주류 2병 서비스가 적용되었습니다.");
    router.refresh();
  }

  async function applyJackpot() {
    if (!window.confirm(`잭팟 777을 적용할까요? 소주·병맥주 ${formatWon(data.jackpotEligibleAmount)}이 할인됩니다.`)) return;
    const result = await post("/api/benefits/jackpot", {
      tableSessionId, idempotencyKey: jackpotKey.current,
    }, "jackpot");
    if (!result) return;
    setMessage("잭팟 777이 적용되었습니다. 소주·병맥주가 모두 할인됩니다.");
    router.refresh();
  }

  async function cancelLine(line: CheckoutData["lines"][number]) {
    const label = line.optionLabel ? `${line.name} (${line.optionLabel})` : line.name;
    const benefitNote = data.discounts.length > 0 ? "\n적용된 할인은 해제되며, 취소 후 다시 적용해야 합니다." : "";
    if (!window.confirm(`${label} 1개를 취소할까요?${benefitNote}`)) return;
    const result = await post("/api/checkout/cancel-items", {
      tableSessionId,
      items: [{ orderItemId: line.orderItemId, quantity: 1 }],
      reasonCode: cancelReason,
      reasonDetail: null,
      idempotencyKey: crypto.randomUUID(),
    }, `cancel-${line.orderItemId}`);
    if (!result) return;
    if (result.cancellation?.session_status === "OPEN") {
      router.push(`/tables/${tableCode}`); router.refresh(); return;
    }
    const revoked = result.cancellation?.revoked_benefits ?? 0;
    setMessage(revoked > 0 ? `${label} 1개를 취소했습니다. 할인이 해제되었으니 다시 적용해 주세요.` : `${label} 1개를 취소했습니다.`);
    router.refresh();
  }

  async function confirmCoinReclaim() {
    if (!data.activeBenefit || !physicalCoinsReclaimed) return;
    const result = await post("/api/benefits/liquor-coin-reclaim", {
      benefitApplicationId: data.activeBenefit.id,
      physicalCoinsReclaimed: true,
      idempotencyKey: reclaimKey.current,
    }, "coin-reclaim");
    if (!result) return;
    setPhysicalCoinsReclaimed(false);
    setMessage("실물 코인 회수 완료가 감사 기록에 저장되었습니다.");
    router.refresh();
  }

  async function reopen() {
    const result = await post("/api/checkout/reopen", { tableSessionId, reason: reopenReason }, "reopen");
    if (!result) return;
    router.push(`/tables/${tableCode}/order`); router.refresh();
  }

  async function pay() {
    if (!confirmed || reclaimOutstanding) return;
    const result = await post(data.tableKind === "MEETING" ? "/api/meetings/checkout/complete" : "/api/payments", {
      tableSessionId, expectedVersion: data.version, transferConfirmed: confirmed, idempotencyKey: paymentKey.current,
    }, "payment");
    if (!result) return;
    router.push("/tables"); router.refresh();
  }

  return <div className={styles.grid}>
    <section className={styles.card}>
      <p className={styles.eyebrow}>최종 금액</p>
      <dl className={styles.summary}>
        {data.tableKind === "MEETING" ? <>
          <div><dt>예약 표시명</dt><dd>{data.meetingGuestName ?? "미팅팀"}</dd></div>
          <div><dt>선입금</dt><dd>{formatWon(data.meetingDepositAmount)} · {data.meetingDepositConfirmed ? "확인" : "미확인"}</dd></div>
          <div><dt>기본 메뉴 기준가</dt><dd>{formatWon(data.includedReferenceAmount)} · 수납 제외</dd></div>
          <div><dt>추가 주문</dt><dd>{formatWon(data.grossAmount)}</dd></div>
        </> : <>
          <div><dt>주문 총액</dt><dd>{formatWon(data.grossAmount)}</dd></div>
          {data.discounts.length === 0 ? <div><dt>할인</dt><dd>없음</dd></div> : data.discounts.map((discount) => (
            <div key={discount.id}><dt>{discount.label}</dt><dd>− {formatWon(discount.amount)}</dd></div>
          ))}
        </>}
        <div className={styles.total}><dt>입금 확인 금액</dt><dd>{formatWon(data.collectedAmount)}</dd></div>
        {data.tableKind === "GENERAL" ? <div><dt>코인 원장 잔액</dt><dd>{data.coinBalance}개</dd></div> : null}
      </dl>
      <p className={styles.policy}>{data.tableKind === "MEETING" ? "기본 메뉴와 선입금은 참고 기록이며 현재 추가 주문 수납액에 합산하지 않습니다. 미팅·선입금·기본 메뉴의 최종 업주 정산은 미확정 상태로 별도 보존됩니다." : "고객 계좌이체 결제는 정산 확정과 분리됩니다. 일반 테이블 유료 매출의 업주 몫은 할인 전 금액의 50%로 임시 계산되며, 회원 10% 할인은 동아리가 전액 부담합니다. 코인 교환·미팅 정산은 미확정이어도 고객 결제를 막지 않습니다."}</p>
    </section>

    <section className={styles.card}>
      <div className={styles.linesHeader}>
        <p className={styles.eyebrow}>주문 내역 · {data.lines.filter((line) => line.activeQuantity > 0).length}개 항목</p>
        {data.tableKind === "GENERAL" ? (
          <label className={styles.cancelReason}>취소 사유
            <select value={cancelReason} onChange={(event) => setCancelReason(event.target.value as keyof typeof CANCEL_REASONS)}>
              {Object.entries(CANCEL_REASONS).map(([code, label]) => <option key={code} value={code}>{label}</option>)}
            </select>
          </label>
        ) : null}
      </div>
      <ul className={styles.lines}>
        {data.lines.map((line) => (
          <li key={line.orderItemId} className={line.activeQuantity === 0 ? styles.lineCancelled : undefined}>
            <div className={styles.lineInfo}>
              <strong>{line.name}</strong>
              {line.optionLabel ? <span>{line.optionLabel}</span> : null}
              <span>
                {line.itemType === "PAID" ? `${formatWon(line.unitPrice)} × ${line.activeQuantity}` : line.itemType === "COIN_REWARD" ? `코인 교환 × ${line.activeQuantity}` : `기본 메뉴 × ${line.activeQuantity}`}
                {line.cancelledQuantity > 0 ? ` · 취소 ${line.cancelledQuantity}` : ""}
              </span>
            </div>
            <div className={styles.lineSide}>
              <strong>{line.activeQuantity === 0 ? "취소됨" : formatWon(line.lineTotal)}</strong>
              {data.tableKind === "GENERAL" && line.activeQuantity > 0 ? (
                <button type="button" onClick={() => cancelLine(line)} disabled={pending !== null}>
                  {pending === `cancel-${line.orderItemId}` ? "취소 중…" : "1개 취소"}
                </button>
              ) : null}
            </div>
          </li>
        ))}
      </ul>
    </section>

    {data.tableKind === "GENERAL" ? <section className={styles.card}>
      <p className={styles.eyebrow}>잭팟 이벤트</p>
      <div className={styles.benefit}>
        <div><strong>잭팟 777 · 소주·병맥주 전액 할인</strong><p>확정된 소주·병맥주 {formatWon(data.jackpotEligibleAmount)} 할인 · 생맥주·하이볼 제외 · 회원 10% 할인과 함께 적용 가능</p></div>
        <button type="button" onClick={applyJackpot} disabled={jackpotActive || liquorServiceActive || data.jackpotEligibleAmount <= 0 || pending !== null}>
          {jackpotActive ? "적용됨" : pending === "jackpot" ? "적용 중…" : "잭팟 적용"}
        </button>
      </div>
      {liquorServiceActive ? <p className={styles.policy}>소주·맥주 2병 서비스가 적용되어 있어 잭팟을 함께 쓸 수 없습니다.</p> : null}
    </section> : null}

    {data.tableKind === "GENERAL" ? <section className={styles.card}>
      <p className={styles.eyebrow}>회원 혜택 · 택 1</p>
      <div className={styles.benefit}>
        <div><strong>결제금액 10% 할인</strong><p>코인 무료 메뉴를 제외한 할인 전 유료 주문금액의 10% · 원 미만 버림</p></div>
        <button type="button" onClick={applyPercentBenefit} disabled={Boolean(data.activeBenefit) || !data.percentPolicyConfirmed || pending !== null}>
          {data.activeBenefit ? "적용됨" : pending === "percent-benefit" ? "적용 중…" : "10% 할인 적용"}
        </button>
      </div>
      <div className={styles.benefit}>
        <div><strong>소주·맥주 합계 2병 서비스</strong><p>확정 주문 {data.liquorQuantity}병 · 정확히 10,000원 할인 · 별도 메뉴 미추가</p></div>
        <button type="button" onClick={applyLiquorBenefit} disabled={Boolean(data.activeBenefit) || jackpotActive || data.liquorQuantity < 2 || pending !== null}>
          {data.activeBenefit ? "적용됨" : pending === "liquor-benefit" ? "적용 중…" : "혜택 적용"}
        </button>
      </div>
      {data.activeBenefit?.type === "MEMBER_DRINK_SERVICE" && data.activeBenefit.coinReclaimRequired > 0 ? (
        <div className={styles.reopen}>
          <p><strong>실물 코인 회수</strong><br />
            {reclaimOutstanding
              ? `미회수 ${data.activeBenefit.coinReclaimRequired - data.activeBenefit.coinReclaimCompleted}개`
              : `실제 회수 완료 ${data.activeBenefit.coinReclaimCompleted}개`}
          </p>
          {reclaimOutstanding ? <>
            <label className={styles.confirm}>
              <input type="checkbox" checked={physicalCoinsReclaimed} onChange={(event) => setPhysicalCoinsReclaimed(event.target.checked)} />
              고객에게 지급했던 실물 코인을 실제로 회수했습니다.
            </label>
            <button type="button" onClick={confirmCoinReclaim} disabled={!physicalCoinsReclaimed || pending !== null}>
              {pending === "coin-reclaim" ? "저장 중…" : "실제 회수 완료 기록"}
            </button>
          </> : null}
        </div>
      ) : null}
    </section> : null}

    <section className={styles.card}>
      <p className={styles.eyebrow}>계좌이체</p>
      <label className={styles.confirm}>
        <input type="checkbox" checked={confirmed} onChange={(event) => setConfirmed(event.target.checked)} />
        {data.collectedAmount > 0 ? `계좌에 ${formatWon(data.collectedAmount)} 입금된 것을 직접 확인했습니다.` : "추가 주문금이 없으며 현재 미팅팀 마감을 확인했습니다."}
      </label>
      <button className={styles.payButton} type="button" onClick={pay} disabled={!confirmed || reclaimOutstanding || pending !== null}>
        {pending === "payment" ? "처리 중…" : data.tableKind === "MEETING" ? "확인 · 미팅팀 마감" : "입금 확인 · 결제 완료"}
      </button>
      {data.tableKind === "GENERAL" ? <div className={styles.reopen}>
        <label>주문을 다시 받을 사유<input value={reopenReason} maxLength={200} onChange={(event) => setReopenReason(event.target.value)} placeholder="예: 추가 주문 요청" /></label>
        <button type="button" onClick={reopen} disabled={reopenReason.trim().length < 2 || pending !== null}>결제 대기 해제</button>
      </div> : null}
      {message ? <p className={styles.message} role="status">{message}</p> : null}
    </section>
  </div>;
}
