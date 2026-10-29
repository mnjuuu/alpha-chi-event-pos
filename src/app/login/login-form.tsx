"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";

export function StaffLoginForm() {
  const router = useRouter();
  const [message, setMessage] = useState("");
  const [pending, setPending] = useState(false);

  async function onSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setPending(true);
    setMessage("");

    const form = new FormData(event.currentTarget);
    const response = await fetch("/api/auth/staff/login", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        accessCode: form.get("accessCode"),
        personalCode: form.get("personalCode"),
      }),
    });
    const result = (await response.json()) as { error?: string; staff?: { displayName: string } };

    if (response.ok) {
      setMessage(`${result.staff?.displayName ?? "직원"}님, 로그인되었습니다.`);
      router.replace("/tables");
      router.refresh();
    } else {
      setMessage(result.error ?? "로그인에 실패했습니다.");
    }
    setPending(false);
  }

  return (
    <form method="post" onSubmit={onSubmit} className="login-form">
      <label>
        공용 접근코드
        <input name="accessCode" type="password" autoComplete="off" required />
      </label>
      <label>
        개인 식별코드 3자리
        <input
          name="personalCode"
          type="password"
          inputMode="numeric"
          pattern="[0-9]{3}"
          maxLength={3}
          autoComplete="off"
          required
        />
      </label>
      <button type="submit" disabled={pending}>
        {pending ? "확인 중…" : "직원 로그인"}
      </button>
      {message && <p role="status">{message}</p>}
    </form>
  );
}
