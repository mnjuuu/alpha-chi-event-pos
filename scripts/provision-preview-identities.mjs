import { createHash } from "node:crypto";
import bcrypt from "bcryptjs";
import { createClient } from "@supabase/supabase-js";

const staffDefinitions = [
  { id: "e0000000-0000-4000-8000-000000000001", displayName: "시연 직원 1", envName: "DEMO_STAFF_1_CODE" },
  { id: "e0000000-0000-4000-8000-000000000002", displayName: "시연 직원 2", envName: "DEMO_STAFF_2_CODE" },
  { id: "e0000000-0000-4000-8000-000000000003", displayName: "시연 직원 3", envName: "DEMO_STAFF_3_CODE" },
];

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

function sha256(value) {
  return createHash("sha256").update(value, "utf8").digest("hex");
}

function assertPreviewTarget(projectRef, rawUrl) {
  if (!/^[a-z0-9]{20}$/.test(projectRef)) {
    throw new Error("PREVIEW_SUPABASE_PROJECT_REF must be a 20-character project ref");
  }

  const url = new URL(rawUrl);
  if (
    url.protocol !== "https:" ||
    url.hostname !== `${projectRef}.supabase.co` ||
    (url.pathname !== "/" && url.pathname !== "") ||
    url.username ||
    url.password ||
    url.search ||
    url.hash
  ) {
    throw new Error("PREVIEW_SUPABASE_URL does not match the confirmed dedicated project ref");
  }

  const confirmation = required("PREVIEW_WRITE_CONFIRMATION");
  if (confirmation !== `alpha-chi-event-pos-preview:${projectRef}`) {
    throw new Error("PREVIEW_WRITE_CONFIRMATION does not confirm this exact project ref");
  }
}

async function expectOk(promise, label) {
  const { data, error } = await promise;
  if (error) throw new Error(`${label}: ${error.code ?? "error"} ${error.message}`);
  return data;
}

async function findAdminUser(admin, email) {
  for (let page = 1; page <= 10; page += 1) {
    const result = await admin.auth.admin.listUsers({ page, perPage: 100 });
    if (result.error) throw new Error(`find demo administrator: ${result.error.message}`);
    const match = result.data.users.find((user) => user.email?.toLowerCase() === email);
    if (match) return match;
    if (result.data.users.length < 100) return null;
  }
  throw new Error("administrator lookup exceeded the bounded page limit");
}

const projectRef = required("PREVIEW_SUPABASE_PROJECT_REF");
const supabaseUrl = required("PREVIEW_SUPABASE_URL");
assertPreviewTarget(projectRef, supabaseUrl);

const codes = staffDefinitions.map(({ envName }) => required(envName));
if (codes.some((code) => !/^\d{3}$/.test(code))) {
  throw new Error("demo staff codes must each be exactly three digits");
}
if (new Set(codes).size !== codes.length) {
  throw new Error("demo staff codes must be unique");
}

const adminEmail = required("DEMO_ADMIN_EMAIL").trim().toLowerCase();
const adminPassword = required("DEMO_ADMIN_PASSWORD");
if (!/^\S+@\S+\.\S+$/.test(adminEmail) || adminPassword.length < 12) {
  throw new Error("demo administrator email or password does not meet the minimum format");
}

if (process.argv.includes("--validate-only")) {
  console.log(JSON.stringify({
    targetProjectRef: projectRef,
    virtualStaffDefinitionsValid: staffDefinitions.length,
    administratorDefinitionValid: true,
    remoteWritePerformed: false,
    credentialsPrinted: false,
  }, null, 2));
  process.exit(0);
}

const admin = createClient(supabaseUrl, required("PREVIEW_SUPABASE_SECRET_KEY"), {
  auth: { autoRefreshToken: false, persistSession: false },
});

const staffRows = await Promise.all(staffDefinitions.map(async (definition, index) => ({
  id: definition.id,
  display_name: definition.displayName,
  code_lookup: sha256(codes[index]),
  code_hash: await bcrypt.hash(codes[index], 10),
  is_active: true,
})));

await expectOk(
  admin.from("staff").upsert(staffRows, { onConflict: "id" }),
  "provision virtual demo staff",
);

let adminUser = await findAdminUser(admin, adminEmail);
if (adminUser) {
  const update = await admin.auth.admin.updateUserById(adminUser.id, {
    password: adminPassword,
    email_confirm: true,
  });
  if (update.error || !update.data.user) {
    throw new Error(`update demo administrator: ${update.error?.message ?? "missing user"}`);
  }
  adminUser = update.data.user;
} else {
  const create = await admin.auth.admin.createUser({
    email: adminEmail,
    password: adminPassword,
    email_confirm: true,
  });
  if (create.error || !create.data.user) {
    throw new Error(`create demo administrator: ${create.error?.message ?? "missing user"}`);
  }
  adminUser = create.data.user;
}

await expectOk(admin.from("admin_profiles").upsert({
  auth_user_id: adminUser.id,
  email: adminEmail,
  is_active: true,
  mfa_required: false,
}, { onConflict: "auth_user_id" }), "provision demo administrator profile");

console.log(JSON.stringify({
  targetProjectRef: projectRef,
  virtualStaffProvisioned: staffRows.length,
  administratorProvisioned: true,
  credentialsPrinted: false,
}, null, 2));
