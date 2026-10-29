"use client";
import { useRouter } from "next/navigation";
import { useRef, useState } from "react";
import styles from "../../admin.module.css";

export function ExpenseCorrectionForm({ expenseId }: { expenseId: string }) {
  const router=useRouter(); const [message,setMessage]=useState(""); const [pending,setPending]=useState(false);
  const retryKey=useRef<string|null>(null);
  async function submit(formData:FormData){setPending(true);setMessage("");const cancellation=formData.get("cancel")==="on";
    const idempotencyKey=retryKey.current??crypto.randomUUID();retryKey.current=idempotencyKey;
    try{const response=await fetch("/api/admin/expenses",{method:"PATCH",headers:{"content-type":"application/json"},body:JSON.stringify({
      expenseId,newAmount:cancellation?null:Number(formData.get("newAmount")),reason:formData.get("reason"),idempotencyKey,
    })});const body=await response.json().catch(()=>({})) as{error?:string};if(!response.ok){setMessage(body.error??"정정하지 못했습니다.");return;}retryKey.current=null;setMessage("새 정정 이력을 기록했습니다.");router.refresh();}
    catch{setMessage("네트워크 연결을 확인한 뒤 같은 정정을 다시 시도해 주세요.");}finally{setPending(false);}}
  return <details className={styles.correction}><summary>정정 또는 취소</summary><form className={styles.compactForm} action={submit} onChange={()=>{retryKey.current=null;}}>
    <label>정정 금액<input name="newAmount" type="number" min={1} max={100000000} /></label>
    <label>사유<input name="reason" minLength={2} maxLength={200} required /></label>
    <label className={styles.checkboxLabel}><input name="cancel" type="checkbox" /> 금액 정정 대신 이 비용 취소</label>
    <button className={styles.secondaryButton} disabled={pending}>{pending?"처리 중…":"새 이력 기록"}</button>{message&&<p>{message}</p>}
  </form></details>;
}
