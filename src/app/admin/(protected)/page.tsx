import { tableDisplayName } from "@/lib/tables/model";
import { getAdminOperationalOverview } from "@/lib/admin/overview";
import type { AdminTableStatus } from "@/lib/admin/overview-model";
import { AdminRefreshButton } from "./refresh-button";
import styles from "../admin.module.css";

export const dynamic = "force-dynamic";

const tableStatusMeta: Record<AdminTableStatus, { label: string; className: string }> = {
  EMPTY: { label: "비어 있음", className: styles.statusEmpty },
  OCCUPIED: { label: "이용 중", className: styles.statusOccupied },
  CHECKOUT_PENDING: { label: "결제 대기", className: styles.statusCheckout },
  RESERVED: { label: "예약", className: styles.statusReserved },
};

const meetingStatusLabels: Record<string, string> = {
  CONFIRMED: "예약 확정",
  MENU_CONFIRMED: "메뉴 확정",
  KITCHEN_NOTIFIED: "주방 전달",
  SETUP_COMPLETE: "세팅 완료",
  SEATED: "입장",
  CLOSED: "마감",
  CANCELLED: "취소",
};

const numberFormatter = new Intl.NumberFormat("ko-KR");
const dateTimeFormatter = new Intl.DateTimeFormat("ko-KR", {
  timeZone: "Asia/Seoul",
  month: "numeric",
  day: "numeric",
  hour: "2-digit",
  minute: "2-digit",
});

function won(value: number) {
  return `${numberFormatter.format(value)}원`;
}

function discountWon(value: number) {
  return value > 0 ? `-${won(value)}` : won(0);
}

function dateTime(value: string) {
  return dateTimeFormatter.format(new Date(value));
}

export default async function AdminHomePage() {
  const overview = await getAdminOperationalOverview();
  if (!overview) return null;

  const tableCounts = [
    ["전체", overview.tables.total],
    ["비어 있음", overview.tables.empty],
    ["이용 중", overview.tables.occupied],
    ["결제 대기", overview.tables.checkoutPending],
    ["예약", overview.tables.reserved],
  ];

  return (
    <div className={styles.dashboard}>
      <section className={styles.dashboardHeading}>
        <div>
          <p className={styles.eyebrow}>P7-2 READ-ONLY OPERATIONS</p>
          <h1>운영 현황</h1>
          <p className={styles.muted}>
            행사 시작부터 현재까지의 누적 집계입니다. 마지막 조회 {dateTime(overview.generatedAt)}
          </p>
        </div>
        <AdminRefreshButton />
      </section>

      <section aria-labelledby="table-summary-title">
        <div className={styles.sectionHeading}>
          <div>
            <h2 id="table-summary-title">테이블 현황</h2>
            <p>활성 테이블의 현재 상태와 결제 전 주문금액만 표시합니다.</p>
          </div>
          <strong>{won(overview.tables.unpaidGrossAmount)} 결제 전</strong>
        </div>
        <div className={styles.metricGrid}>
          {tableCounts.map(([label, value]) => (
            <article className={styles.metricCard} key={label}>
              <span>{label}</span>
              <strong>{numberFormatter.format(value as number)}</strong>
            </article>
          ))}
        </div>
        <div className={styles.tableGrid}>
          {overview.tables.items.map((table) => {
            const status = tableStatusMeta[table.status];
            return (
              <article className={styles.tableCard} key={table.id}>
                <div className={styles.tableCardHeading}>
                  <div>
                    <strong>{tableDisplayName(table.label)}</strong>
                    <span>{table.kind === "MEETING" ? "미팅" : "일반"}</span>
                  </div>
                  <span className={`${styles.statusBadge} ${status.className}`}>{status.label}</span>
                </div>
                <dl>
                  <div>
                    <dt>결제 전 주문</dt>
                    <dd>{won(table.unpaidAmount)}</dd>
                  </div>
                  {table.openedAt && (
                    <div>
                      <dt>이용 시작</dt>
                      <dd>{dateTime(table.openedAt)}</dd>
                    </div>
                  )}
                  {table.nextReservationAt && (
                    <div>
                      <dt>다음 예약</dt>
                      <dd>{dateTime(table.nextReservationAt)}</dd>
                    </div>
                  )}
                </dl>
              </article>
            );
          })}
        </div>
      </section>

      <section className={styles.twoColumnGrid}>
        <article className={styles.panel} aria-labelledby="payment-title">
          <div className={styles.sectionHeading}>
            <div>
              <h2 id="payment-title">매출 · 할인 · 결제</h2>
              <p>완료 상태 결제 스냅샷 기준</p>
            </div>
          </div>
          <dl className={styles.dataList}>
            <div><dt>완료 결제</dt><dd>{overview.payments.completedCount}건</dd></div>
            <div><dt>할인 전 주문금액</dt><dd>{won(overview.payments.grossAmount)}</dd></div>
            <div><dt>회원 할인</dt><dd>{discountWon(overview.payments.memberDiscountAmount)}</dd></div>
            <div><dt>수동 할인 스냅샷</dt><dd>{discountWon(overview.payments.manualDiscountAmount)}</dd></div>
            <div className={styles.totalRow}><dt>실제 계좌이체 수납</dt><dd>{won(overview.payments.collectedAmount)}</dd></div>
          </dl>
          <p className={styles.note}>수동 할인은 별도 관리자 화면에서 적용하며 정산 정책은 미확정 상태로 유지합니다.</p>
        </article>

        <article className={styles.panel} aria-labelledby="benefit-title">
          <div className={styles.sectionHeading}>
            <div>
              <h2 id="benefit-title">혜택 현황</h2>
              <p>취소되지 않은 혜택 기준</p>
            </div>
          </div>
          <dl className={styles.dataList}>
            <div><dt>회원 10% 할인</dt><dd>{overview.benefits.memberPercentCount}건 · {won(overview.benefits.memberPercentAmount)}</dd></div>
            <div><dt>주류 2병 서비스</dt><dd>{overview.benefits.memberDrinkCount}건 · {won(overview.benefits.memberDrinkAmount)}</dd></div>
            <div><dt>실물 코인 미회수</dt><dd>{overview.benefits.pendingCoinReclaimQuantity}개</dd></div>
            <div><dt>수동 할인 기록</dt><dd>{overview.benefits.manualCount}건 · {won(overview.benefits.manualAmount)}</dd></div>
          </dl>
        </article>

        <article className={styles.panel} aria-labelledby="coin-title">
          <div className={styles.sectionHeading}>
            <div>
              <h2 id="coin-title">코인 현황</h2>
              <p>append-only 원장 누적</p>
            </div>
          </div>
          <dl className={styles.dataList}>
            <div><dt>지급</dt><dd>{overview.coins.earned}개</dd></div>
            <div><dt>사용</dt><dd>{overview.coins.redeemed}개</dd></div>
            <div><dt>조정 · 정정 순변동</dt><dd>{overview.coins.netAdjustments}개</dd></div>
            <div className={styles.totalRow}><dt>전체 순잔액</dt><dd>{overview.coins.netBalance}개</dd></div>
            <div><dt>코인 무료 제공 메뉴</dt><dd>{overview.coins.rewardItemQuantity}개</dd></div>
          </dl>
        </article>

        <article className={styles.panel} aria-labelledby="meeting-title">
          <div className={styles.sectionHeading}>
            <div>
              <h2 id="meeting-title">미팅 운영</h2>
              <p>예약 및 준비 상태</p>
            </div>
          </div>
          <dl className={styles.dataList}>
            <div><dt>진행 중 예약</dt><dd>{overview.meetings.activeCount}건</dd></div>
            <div><dt>선입금 확인 예약</dt><dd>{overview.meetings.depositConfirmedCount}건</dd></div>
            {Object.entries(overview.meetings.statusCounts).map(([status, count]) => (
              <div key={status}>
                <dt>{meetingStatusLabels[status] ?? status}</dt>
                <dd>{count}건</dd>
              </div>
            ))}
          </dl>
        </article>
      </section>

      <section className={styles.unconfirmedPanel} aria-labelledby="unconfirmed-title">
        <div className={styles.sectionHeading}>
          <div>
            <p className={styles.warningLabel}>정산 정책 미확정</p>
            <h2 id="unconfirmed-title">참고값 — 최종 정산 합계가 아닙니다</h2>
            <p>아래 금액은 서로 합산하거나 업주 지급액·동아리 수익으로 확정하지 않습니다.</p>
          </div>
        </div>
        <div className={styles.unconfirmedGrid}>
          <article><span>잠정 결제</span><strong>{overview.unconfirmed.provisionalPaymentCount}건</strong></article>
          <article><span>잠정 업주 몫 스냅샷</span><strong>{won(overview.unconfirmed.provisionalOwnerShareAmount)}</strong></article>
          <article><span>코인 무료 메뉴 기준가</span><strong>{won(overview.unconfirmed.coinRewardReferenceAmount)}</strong></article>
          <article><span>미팅 기본 메뉴 기준가</span><strong>{won(overview.unconfirmed.meetingIncludedReferenceAmount)}</strong></article>
          <article><span>확인된 미팅 선입금</span><strong>{won(overview.unconfirmed.confirmedMeetingDepositAmount)}</strong></article>
          <article><span>미확정 설정</span><strong>{overview.unconfirmed.unconfirmedSettingCount}개</strong></article>
        </div>
      </section>
    </div>
  );
}
