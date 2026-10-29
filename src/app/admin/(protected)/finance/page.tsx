import { getExpenseSettingsOverview } from "@/lib/admin/expenses";
import { ExpenseForm } from "./expense-form";
import { ExpenseCorrectionForm } from "./expense-correction-form";
import styles from "../../admin.module.css";
export const dynamic="force-dynamic";
const f=new Intl.NumberFormat("ko-KR"); const won=(v:number)=>`${f.format(v)}원`;
export default async function FinancePage(){const data=await getExpenseSettingsOverview();if(!data)return null;return <div className={styles.dashboard}>
  <section className={styles.dashboardHeading}><div><p className={styles.eyebrow}>P7-4 EXPENSES & SETTINGS</p><h1>비용 · 정산 설정</h1><p className={styles.muted}>비용은 이력을 삭제하지 않고 정정하며, 설정은 읽기 전용입니다.</p></div></section>
  <section className={styles.twoColumnGrid}><article className={styles.panel}><h2>비용 기록</h2><ExpenseForm /></article><article className={styles.panel}><h2>현재 유효 비용</h2><p className={styles.largeValue}>{won(data.effectiveExpenseAmount)}</p><p className={styles.note}>미확정 정책 때문에 최종 순이익에는 자동 반영하지 않습니다.</p></article></section>
  <section><div className={styles.sectionHeading}><div><h2>비용 이력</h2><p>최근 100개 원본·정정·취소 행</p></div></div><div className={styles.listPanel}>{data.expenses.map(e=><article key={e.id} className={styles.listRow}><div><strong>{e.description}</strong><span>{e.entryKind} · {e.isEffective?"현재 유효":"이력"}</span></div><strong>{won(e.amount)}</strong>{e.reason&&<p>{e.reason}</p>}{e.isEffective&&<ExpenseCorrectionForm expenseId={e.id}/>}</article>)}</div></section>
  <section><div className={styles.sectionHeading}><div><h2>정산 설정</h2><p>상태와 저장값 조회 전용 — 변경 기능 없음</p></div></div><div className={styles.listPanel}>{data.settings.map(s=><article key={s.key} className={styles.listRow}><div><strong>{s.key}</strong><span>{s.status}</span></div><code>{JSON.stringify(s.value)}</code></article>)}</div></section>
  </div>}
