import { getAdminSettlementOverview } from "@/lib/admin/settlement";
import styles from "../../admin.module.css";

export const dynamic = "force-dynamic";
const formatter = new Intl.NumberFormat("ko-KR");
const won = (value: number) => `${formatter.format(value)}원`;

export default async function AdminSettlementPage() {
  const overview = await getAdminSettlementOverview();
  if (!overview) return null;
  const general = overview.confirmedGeneral;
  const uncertain = overview.unconfirmed;

  return (
    <div className={styles.dashboard}>
      <section className={styles.dashboardHeading}>
        <div>
          <p className={styles.eyebrow}>P7-3 SETTLEMENT READ MODEL</p>
          <h1>정산 현황</h1>
          <p className={styles.muted}>확정 정책과 미확정 참고값을 합산하지 않습니다.</p>
        </div>
      </section>

      <section className={styles.twoColumnGrid}>
        <article className={styles.panel}>
          <div className={styles.sectionHeading}><div><h2>확정된 일반 매출 기준</h2><p>완료·미취소 결제 스냅샷 기준</p></div></div>
          <dl className={styles.dataList}>
            <div><dt>일반 결제</dt><dd>{general.paymentCount}건</dd></div>
            <div><dt>할인 전 유료 주문</dt><dd>{won(general.grossAmount)}</dd></div>
            <div><dt>회원 10% 동아리 부담</dt><dd>{won(general.memberPercentClubBurdenAmount)}</dd></div>
            <div><dt>실제 수납</dt><dd>{won(general.collectedAmount)}</dd></div>
            <div className={styles.totalRow}><dt>업주 몫 — 할인 전 50%</dt><dd>{won(general.ownerShareAmount)}</dd></div>
            <div><dt>비용·미확정 조정 전 현금 잔액</dt><dd>{won(general.cashRemainderBeforeExpenses)}</dd></div>
          </dl>
        </article>

        <article className={styles.panel}>
          <div className={styles.sectionHeading}><div><h2>기록된 비용</h2><p>아직 최종 정산에 반영하지 않음</p></div></div>
          <dl className={styles.dataList}>
            <div><dt>현재 비용 기록</dt><dd>{won(overview.recordedExpenses.amount)}</dd></div>
            <div><dt>최종 정산 반영</dt><dd>아니요</dd></div>
          </dl>
          <p className={styles.note}>비용의 최종 정산 반영 방식이 확정되기 전에는 순이익을 계산하지 않습니다.</p>
        </article>
      </section>

      <section className={styles.unconfirmedPanel}>
        <div className={styles.sectionHeading}><div><p className={styles.warningLabel}>미확정 정책</p><h2>최종 지급액에 포함하지 않는 참고값</h2><p>각 값은 서로 더하지 않으며 정산 확정 기능도 제공하지 않습니다.</p></div></div>
        <div className={styles.unconfirmedGrid}>
          <article><span>수동 할인</span><strong>{uncertain.manualDiscountPaymentCount}건 · {won(uncertain.manualDiscountAmount)}</strong></article>
          <article><span>코인 무료 메뉴</span><strong>{uncertain.coinRewardQuantity}개 · {won(uncertain.coinRewardReferenceAmount)}</strong></article>
          <article><span>미팅 추가 주문 수납</span><strong>{uncertain.meetingPaymentCount}건 · {won(uncertain.meetingAdditionalOrderCollectedAmount)}</strong></article>
          <article><span>확인된 미팅 선입금</span><strong>{uncertain.meetingConfirmedDepositCount}건 · {won(uncertain.meetingConfirmedDepositAmount)}</strong></article>
          <article><span>미팅 기본 메뉴 기준가</span><strong>{won(uncertain.meetingIncludedReferenceAmount)}</strong></article>
          <article><span>최종 정산</span><strong>산출 불가</strong></article>
        </div>
      </section>
    </div>
  );
}
