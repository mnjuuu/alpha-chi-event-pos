import { TEST_DATA_TABLE_LABELS, getTestDataResetStatus } from "@/lib/admin/test-data-reset";
import { ResetPanel } from "./reset-panel";
import { LockPanel } from "./lock-panel";
import styles from "../../admin.module.css";

export const dynamic = "force-dynamic";

const formatter = new Intl.DateTimeFormat("ko-KR", { timeZone: "Asia/Seoul", dateStyle: "short", timeStyle: "short" });

export default async function DataResetPage() {
  const status = await getTestDataResetStatus();
  if (!status) return null;
  const rows = Object.entries(TEST_DATA_TABLE_LABELS).map(([key, label]) => ({ key, label, count: status.counts[key] ?? 0 }));
  const total = rows.reduce((sum, row) => sum + row.count, 0);

  return (
    <div className={styles.dashboard}>
      <section className={styles.dashboardHeading}>
        <div>
          <p className={styles.eyebrow}>BETA → 실제 운영 전환</p>
          <h1>테스트 데이터 초기화</h1>
          <p className={styles.muted}>
            베타 테스트 중 쌓인 주문·매출·코인·테이블 회차 기록만 지웁니다. 메뉴, 가격, 세트 구성, 테이블, 직원, 설정, 비용 기록은 그대로 둡니다.
          </p>
        </div>
      </section>

      {status.locked ? (
        <section className={styles.unconfirmedPanel}>
          <p className={styles.warningLabel}>잠김</p>
          <h2>실제 운영 전환이 완료되어 초기화를 사용할 수 없습니다</h2>
          <p className={styles.muted}>운영 데이터 보호를 위해 이 화면에서는 다시 열 수 없습니다. 꼭 필요하면 DB 관리자가 설정을 직접 변경해야 합니다.</p>
        </section>
      ) : (
        <section className={styles.twoColumnGrid}>
          <article className={styles.panel}>
            <h2>지워질 데이터</h2>
            <table className={styles.resetTable}>
              <tbody>
                {rows.map((row) => (
                  <tr key={row.key}><th scope="row">{row.label}</th><td>{row.count.toLocaleString("ko-KR")}건</td></tr>
                ))}
              </tbody>
              <tfoot><tr><th scope="row">합계</th><td>{total.toLocaleString("ko-KR")}건</td></tr></tfoot>
            </table>
            <ResetPanel total={total} />
          </article>
          <article className={styles.unconfirmedPanel}>
            <p className={styles.warningLabel}>실제 운영 전환 후</p>
            <h2>초기화 기능 잠그기</h2>
            <p>운영을 시작하면 잠가 두세요. 잠근 뒤에는 이 메뉴가 사라지고 초기화 요청도 DB에서 거부됩니다.</p>
            <LockPanel />
          </article>
        </section>
      )}

      <section className={styles.panel}>
        <h2>초기화 백업 기록</h2>
        {status.archives.length === 0 ? <p className={styles.muted}>아직 초기화한 적이 없습니다.</p> : (
          <ul className={styles.archiveList}>
            {status.archives.map((archive) => {
              const count = Object.values(archive.rowCounts).reduce((sum, value) => sum + value, 0);
              return (
                <li key={archive.id}>
                  <span>{formatter.format(new Date(archive.createdAt))} · {count.toLocaleString("ko-KR")}건 삭제</span>
                  <a className={styles.downloadButton} href={`/api/admin/test-data-reset/archives/${archive.id}`}>백업 내려받기</a>
                </li>
              );
            })}
          </ul>
        )}
      </section>
    </div>
  );
}
