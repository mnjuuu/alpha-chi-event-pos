import { StaffLoginForm } from "./login-form";
import styles from "./page.module.css";

export default function LoginPage() {
  return (
    <main className={styles.main}>
      <section className={styles.card}>
        <p className={styles.eyebrow}>ALPHA-CHI HALLOWEEN</p>
        <h1>EVENT POS</h1>
        <p>공용 접근코드와 개인 식별코드를 입력하세요.</p>
        <StaffLoginForm />
      </section>
    </main>
  );
}
