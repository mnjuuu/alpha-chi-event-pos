import Link from "next/link";
import { notFound, redirect } from "next/navigation";
import { getCurrentStaff } from "@/lib/auth/current-staff";
import { getCheckoutData } from "@/lib/checkout/data";
import { tableDisplayName } from "@/lib/tables/model";
import { getTableOverviewByCode } from "@/lib/tables/overview";
import { CheckoutWorkspace } from "./checkout-workspace";
import { CancelCheckoutButton } from "../session-actions";
import styles from "./checkout.module.css";

export const dynamic = "force-dynamic";

export default async function CheckoutPage({ params }: { params: Promise<{ tableId: string }> }) {
  const staff = await getCurrentStaff();
  if (!staff) redirect("/login");
  const { tableId } = await params;
  const table = await getTableOverviewByCode(tableId.toUpperCase());
  if (!table) notFound();
  if (!table.activeSessionId || table.activeSessionStatus !== "CHECKOUT_PENDING") redirect(`/tables/${table.code}`);
  const data = await getCheckoutData(table.activeSessionId);
  return <main className={styles.main}>
    <header className={styles.header}>
      <div>
        {table.kind === "GENERAL" ? (
          <CancelCheckoutButton
            tableSessionId={table.activeSessionId}
            href={`/tables/${table.code}`}
            label={`← 결제 취소하고 ${tableDisplayName(table.label)} 테이블로`}
            className={styles.backButton}
            errorClassName={styles.message}
          />
        ) : (
          <Link href={`/tables/${table.code}`} className={styles.backLink}>← {tableDisplayName(table.label)} 테이블로</Link>
        )}
        <p className={styles.eyebrow}>ALPHA-CHI CHECKOUT</p>
        <h1>{tableDisplayName(table.label)} 결제</h1>
        <p>{staff.displayName}님 · 주문 변경이 잠긴 상태입니다.</p>
      </div>
    </header>
    <CheckoutWorkspace tableCode={table.code} tableSessionId={table.activeSessionId} data={data} />
  </main>;
}
