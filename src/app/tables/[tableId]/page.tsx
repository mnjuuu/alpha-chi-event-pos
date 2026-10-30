import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { STATUS_META, formatReservationTime, formatWon, tableDisplayName } from "@/lib/tables/model";
import { getTableOverviewByCode } from "@/lib/tables/overview";
import { StartSessionButton } from "./start-session-button";
import { CheckoutStartButton } from "./checkout-start-button";
import { CancelCheckoutButton, CancelSeatingButton } from "./session-actions";
import styles from "../page.module.css";

export const dynamic = "force-dynamic";

export default async function TableDetailPage({ params }: { params: Promise<{ tableId: string }> }) {
  const staff = await getCurrentStaff();
  if (!staff) redirect("/login");

  const { tableId } = await params;
  const table = await getTableOverviewByCode(tableId.toUpperCase());
  if (!table) notFound();

  const status = STATUS_META[table.displayStatus];
  const reservationTime = formatReservationTime(table.nextReservationAt);

  return (
    <main className={styles.detailMain}>
      <Link className={styles.backLink} href="/tables">
        ← 배치도로 돌아가기
      </Link>

      <section className={`${styles.detailCard} ${styles[table.displayStatus.toLowerCase()]}`}>
        <p className={styles.eyebrow}>{table.kind === "MEETING" ? "미팅 테이블" : "일반 테이블"}</p>
        <div className={styles.detailTitle}>
          <h1>{tableDisplayName(table.label)}</h1>
          <span>
            <span aria-hidden="true">{status.symbol}</span> {status.label}
          </span>
        </div>

        <dl className={styles.detailFacts}>
          <div>
            <dt>좌석</dt>
            <dd>{table.capacity}인</dd>
          </div>
          <div>
            <dt>미결제 금액</dt>
            <dd>{formatWon(table.unpaidAmount)}</dd>
          </div>
          {reservationTime && (
            <div>
              <dt>다음 예약</dt>
              <dd>{reservationTime}</dd>
            </div>
          )}
        </dl>

        {!table.isActive ? (
          <p className={styles.notice}>현장 설정에서 비활성화된 테이블입니다.</p>
        ) : table.activeSessionId ? (
          <div className={styles.actionPanel}>
            <p>현재 이용 회차가 열려 있습니다.</p>
            <Link className={styles.primaryButton} href={`/tables/${table.code}/order`}>
              {table.activeSessionStatus === "CHECKOUT_PENDING" ? "주문 내역 확인" : "주문하기 · 추가 주문"}
            </Link>
            {table.activeSessionStatus === "CHECKOUT_PENDING" ? (
              <>
                <Link className={styles.primaryButton} href={`/tables/${table.code}/checkout`}>결제 화면으로</Link>
                {table.kind === "GENERAL" ? (
                  <CancelCheckoutButton
                    tableSessionId={table.activeSessionId}
                    href={`/tables/${table.code}`}
                    className={styles.secondaryButton}
                    errorClassName={styles.errorMessage}
                  />
                ) : null}
              </>
            ) : table.kind === "MEETING" || table.unpaidAmount > 0 ? (
              <CheckoutStartButton tableSessionId={table.activeSessionId} tableCode={table.code} tableKind={table.kind} />
            ) : null}
            {table.kind === "GENERAL" && table.activeSessionStatus === "OPEN" && table.unpaidAmount === 0 ? (
              <CancelSeatingButton
                tableSessionId={table.activeSessionId}
                tableName={tableDisplayName(table.label)}
                className={styles.secondaryButton}
                errorClassName={styles.errorMessage}
              />
            ) : null}
          </div>
        ) : table.kind === "MEETING" ? (
          <div className={styles.actionPanel}>
            <p>미팅 예약 등록과 준비 완료 후 입장 처리할 수 있습니다.</p>
            <Link className={styles.primaryButton} href="/meetings">미팅 예약 · 준비 현황</Link>
          </div>
        ) : (
          <div className={styles.actionPanel}>
            <p>빈 테이블입니다. 손님 입장 후 이용 회차를 시작하세요.</p>
            <StartSessionButton tableId={table.id} />
          </div>
        )}
      </section>
    </main>
  );
}
