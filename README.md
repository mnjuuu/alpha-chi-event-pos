# ALPHA-CHI EVENT POS

Mobile-first event POS for the 2026 ALPHA-CHI Halloween event.

This repository is intentionally isolated from the existing attendance, locker,
portal, and Supabase projects.

## Completed scope (phases 2–8, local validation)

- Next.js + TypeScript project foundation
- Local Supabase configuration and migrations
- Idempotent seeds for 27 staff, 21 physical tables, and 33 menu items
- Staff login using a shared access code, a three-digit personal code, and a
  verified anonymous Supabase Auth session
- Separate email/password administrator login, protected server-rendered admin
  layout, logout, and TOTP enrollment/challenge flow with optional MFA
  enforcement per active administrator profile
- RLS that denies unverified anonymous users access to staff, order, payment,
  and operating data
- Per-staff-code and per-source login throttling: five failures lock only that
  bucket for 15 minutes
- Mobile-first floor map for all 21 physical tables
- Status, unpaid-total, and next-meeting-reservation summaries without loading
  complete order details
- Zone filters and an accessible list-view alternative
- Table detail/selection flow
- Idempotent general-table session start with server-derived staff identity and
  the existing one-active-session database constraint
- Menu search and category filtering with a mobile-first order cart
- Server-authoritative order creation: menu names and prices are snapshotted in
  the database instead of trusted from the browser
- Idempotent order and fulfillment commands, additional orders, request notes,
  and atomic menu-level multi/whole/partial-quantity cancellation with six
  fixed reasons and an append-only staff audit trail
- Partial fulfillment tracking, including independent set-component fulfillment
  without adding component prices to revenue
- Expected coin display for general tables; all fully fulfilled A–F sets earn
  three coins, while meeting tables never accrue coins
- Fulfilled, benefit-linked, coin-ledger-linked, checkout-pending, and paid-item
  cancellation is blocked for an administrator correction workflow
- Append-only coin ledger with fulfillment-based issuance, zero-charge reward
  orders, five/seven/fifteen-coin redemption rules, and reason-required manual
  adjustments; general-table balances may be negative
- Checkout-pending lock with an explicit reopen reason and active-benefit
  revocation
- Confirmed member liquor benefit: exactly two existing soju/beer units and a
  10,000-won discount without creating another physical menu item
- Confirmed member 10% benefit: floor below one won, exclude coin-reward items,
  disallow stacking with the liquor benefit, and charge the full discount to
  the club
- Bank-transfer-only checkout with explicit transfer confirmation, session
  version revalidation, idempotency, and atomic payment/session close
- General-table owner share snapshot at 50% of paid gross before discounts
- Consistent table-session-first locking for order cancellation, fulfillment,
  coin changes, benefits, and checkout
- M01/M02 reservations for the fixed 19:00, 21:00, and 23:00 event slots
- Reservation display name, party size, total deposit confirmation, and exactly
  three advance menu roles (soup, main, and side)
- Audited preparation flow from menu confirmation through kitchen notification,
  setup completion, seating, and closure
- Admission-included menus materialized as non-billable, non-cancellable order
  items so the shared fulfillment UI can be reused safely
- Normal-price meeting additions with no coin accrual and a separate
  bank-transfer checkout at team departure
- Serialized team turnover: a later reservation cannot be seated until the
  previous reservation on that physical table is closed
- Meeting deposits, included-menu reference value, and final owner settlement
  are snapshotted separately and remain explicitly unconfirmed
- Administrator-only RLS for expense and audit-log reads, including AAL2
  enforcement when the administrator profile requires MFA
- Read-only administrator operations dashboard loaded through one DB-authorized
  aggregate RPC: table state, completed payments, discounts, benefits, coin
  ledger, and meeting status
- Provisional owner share, coin-reward reference value, meeting included-menu
  reference value, and confirmed meeting deposits are displayed in a separate
  unconfirmed section and never summed as final settlement
- Administrator settlement read model separates confirmed general sales policy
  from manual-discount, coin-reward, meeting, and expense reference values
- Administrator-only append-only expense recording, correction, cancellation,
  audit trail, and read-only settlement-setting display
- Administrator-only manual discounts for general checkout-pending sessions,
  with member-benefit stacking blocked and settlement left unconfirmed
- Administrator payment void and reprocessing for the latest safe general-table
  session, preserving the original payment and linking its replacement
- Administrator CSV exports for orders, payments, benefits and coins, meetings,
  and separated settlement data with spreadsheet-formula injection protection
- Latest final-event regression: 60 Vitest tests, 385 pgTAP assertions in an
  isolated rebuilt database, TypeScript, production build, scoped DB
  lint/advisors, and Chromium order/partial-cancellation flow at 320/390/430px

Payment voids for sessions with later table activity and for meeting payments,
and final meeting/deposit/included-menu settlement rules remain intentionally
unimplemented until their policies are approved. Phase 8 local concurrency,
load, outage/recovery, Chromium desktop/mobile, regression, and deployment-
readiness checks are complete. Physical-phone/venue-network testing and any
hosted Supabase or Vercel deployment remain unverified.

## Local setup

1. Copy `.env.example` to `.env.local` and fill it with values from the intended
   Supabase project. Never commit `.env.local`.
2. Start Docker Desktop.
3. Run `npm install`.
4. Run `npm run db:start`.
5. Run `npm run dev`.

The local Supabase configuration enables Auth, Database, API, and Realtime.
Storage, Edge Runtime, and Analytics are disabled because this POS does not use
them through phase 7. TOTP enrollment and verification are
enabled; phone MFA remains disabled.

## Verification

```bash
npm test
npm run test:db
npm run typecheck
npm run build
npx supabase db lint --local --schema public,private --level warning --fail-on error
npx supabase db advisors --local --type all --level warn --fail-on error
```

## Remote project safety checklist

Before linking or applying migrations to a hosted Supabase project:

1. Confirm the project reference is dedicated to `alpha-chi-event-pos`.
2. Confirm it is not used by attendance, locker, portal, or another service.
3. Configure anonymous Auth and email Auth for this project.
4. Configure the shared access code, secret key, and rate-limit pepper only in
   the deployment environment.
5. Create administrator Auth users separately and add matching
   `admin_profiles` rows. Do not place administrator passwords in SQL or source.
6. Run migrations and a dedicated, non-identifying demo Seed against a
   preview/test project before production. Do not reuse `supabase/seed.sql`.
7. Run database tests and Advisors again against the intended target.

This sanitized repository is linked only to the dedicated Seoul Supabase project
`ihmrjedgnzwnwgclhnfx`; 15 base migrations are applied and the two latest
migrations remain pending explicit approval. It contains only
`supabase/seed.preview.sql`, never the operating staff Seed or original Git
history. See `docs/PROJECT_HANDOFF.md` and `docs/FINAL_EVENT_READINESS.md`
before any remote change or deployment.
