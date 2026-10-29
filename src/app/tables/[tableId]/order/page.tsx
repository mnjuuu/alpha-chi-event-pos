import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { getOrderWorkspaceData } from "@/lib/orders/data";
import { formatWon } from "@/lib/tables/model";
import { getTableOverviewByCode } from "@/lib/tables/overview";
import { OrderWorkspace } from "./order-workspace";
import { CoinPanel } from "./coin-panel";
import styles from "./order.module.css";

export const dynamic = "force-dynamic";

export default async function OrderPage({ params }: { params: Promise<{ tableId: string }> }) {
  const staff = await getCurrentStaff();
  if (!staff) redirect("/login");

  const { tableId } = await params;
  const table = await getTableOverviewByCode(tableId.toUpperCase());
  if (!table) notFound();
  if (!table.activeSessionId) redirect(`/tables/${table.code}`);

  const data = await getOrderWorkspaceData(table.activeSessionId);
  const canMutate = table.activeSessionStatus === "OPEN";

  return (
    <main className={styles.main}>
      <header className={styles.header}>
        <div>
          <Link href={`/tables/${table.code}`} className={styles.backLink}>
            ← {table.code} 테이블로
          </Link>
          <p className={styles.eyebrow}>ALPHA-CHI ORDER</p>
          <h1>{table.label} 주문</h1>
          <p>{staff.displayName}님 · 미결제 {formatWon(table.unpaidAmount)}</p>
        </div>
        <Link href="/tables" className={styles.mapLink}>
          배치도
        </Link>
      </header>

      {!canMutate && (
        <p className={styles.lockedNotice} role="status">
          결제 대기 중인 테이블입니다. 주문 추가·취소·제공 처리가 잠겨 있습니다.
        </p>
      )}

      <OrderWorkspace
        tableSessionId={table.activeSessionId}
        tableKind={table.kind}
        canMutate={canMutate}
        menuItems={data.menuItems}
        orders={data.orders}
        cancellations={data.cancellations}
      />
      {table.kind === "GENERAL" ? (
        <CoinPanel tableSessionId={table.activeSessionId} canMutate={canMutate}
          menuItems={data.menuItems} orders={data.orders} coinBalance={data.coinBalance} />
      ) : null}
    </main>
  );
}
