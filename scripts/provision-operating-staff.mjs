import { readFile, stat } from "node:fs/promises";
import { isAbsolute, resolve, sep } from "node:path";
import { createClient } from "@supabase/supabase-js";

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const LOOKUP_PATTERN = /^[0-9a-f]{64}$/;
const BCRYPT_PATTERN = /^\$2[aby]\$10\$[./A-Za-z0-9]{53}$/;

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing required environment variable: ${name}`);
  return value;
}

function assertTarget(projectRef, rawUrl) {
  if (!/^[a-z0-9]{20}$/.test(projectRef)) {
    throw new Error("OPERATING_SUPABASE_PROJECT_REF must be a 20-character project ref");
  }
  const url = new URL(rawUrl);
  if (
    url.protocol !== "https:" ||
    url.hostname !== `${projectRef}.supabase.co` ||
    (url.pathname !== "/" && url.pathname !== "") ||
    url.username || url.password || url.search || url.hash
  ) {
    throw new Error("OPERATING_SUPABASE_URL does not match the confirmed project ref");
  }
  if (required("OPERATING_WRITE_CONFIRMATION") !== `alpha-chi-event-pos-operating:${projectRef}`) {
    throw new Error("OPERATING_WRITE_CONFIRMATION does not confirm this exact project ref");
  }
}

async function loadStaffFile(fileName) {
  if (!isAbsolute(fileName)) throw new Error("OPERATING_STAFF_FILE must be an absolute path");
  const filePath = resolve(fileName);
  const repositoryRoot = resolve(process.cwd());
  if (filePath === repositoryRoot || filePath.startsWith(`${repositoryRoot}${sep}`)) {
    throw new Error("operating staff verifier file must remain outside the Git repository");
  }
  const metadata = await stat(filePath);
  if (!metadata.isFile()) throw new Error("OPERATING_STAFF_FILE must be a regular file");
  if ((metadata.mode & 0o077) !== 0) {
    throw new Error("OPERATING_STAFF_FILE must be readable only by its owner (chmod 600)");
  }

  const parsed = JSON.parse(await readFile(filePath, "utf8"));
  if (!Array.isArray(parsed) || parsed.length !== 27) {
    throw new Error("operating staff verifier file must contain exactly 27 rows");
  }

  const rows = parsed.map((row, index) => {
    if (!row || typeof row !== "object" || Array.isArray(row)) {
      throw new Error(`staff row ${index + 1} must be an object`);
    }
    const keys = Object.keys(row).sort();
    if (keys.join(",") !== "codeHash,codeLookup,displayName,id") {
      throw new Error(`staff row ${index + 1} contains an unexpected or missing field`);
    }
    if (!UUID_PATTERN.test(row.id)) throw new Error(`staff row ${index + 1} has an invalid id`);
    if (typeof row.displayName !== "string" || row.displayName.trim().length < 1 || row.displayName.trim().length > 100) {
      throw new Error(`staff row ${index + 1} has an invalid displayName`);
    }
    if (!LOOKUP_PATTERN.test(row.codeLookup)) throw new Error(`staff row ${index + 1} has an invalid codeLookup`);
    if (!BCRYPT_PATTERN.test(row.codeHash)) throw new Error(`staff row ${index + 1} has an invalid cost-10 codeHash`);
    return {
      id: row.id,
      display_name: row.displayName.trim(),
      code_lookup: row.codeLookup,
      code_hash: row.codeHash,
      is_active: true,
    };
  });

  for (const [label, values] of [
    ["id", rows.map((row) => row.id)],
    ["display name", rows.map((row) => row.display_name)],
    ["code lookup", rows.map((row) => row.code_lookup)],
  ]) {
    if (new Set(values).size !== rows.length) throw new Error(`duplicate operating staff ${label}`);
  }
  return rows;
}

const projectRef = required("OPERATING_SUPABASE_PROJECT_REF");
const supabaseUrl = required("OPERATING_SUPABASE_URL");
assertTarget(projectRef, supabaseUrl);
const staffRows = await loadStaffFile(required("OPERATING_STAFF_FILE"));

if (process.argv.includes("--validate-only")) {
  console.log(JSON.stringify({
    targetProjectRef: projectRef,
    operatingStaffRowsValid: staffRows.length,
    remoteWritePerformed: false,
    credentialVerifiersPrinted: false,
  }, null, 2));
  process.exit(0);
}

const admin = createClient(supabaseUrl, required("OPERATING_SUPABASE_SECRET_KEY"), {
  auth: { autoRefreshToken: false, persistSession: false },
});

const { error: upsertError } = await admin.from("staff").upsert(staffRows, { onConflict: "id" });
if (upsertError) throw new Error(`provision operating staff: ${upsertError.code ?? "error"} ${upsertError.message}`);

const ids = staffRows.map((row) => row.id);
const { data: verifiedRows, error: verifyError } = await admin
  .from("staff")
  .select("id,is_active")
  .in("id", ids);
if (verifyError) throw new Error(`verify operating staff: ${verifyError.code ?? "error"} ${verifyError.message}`);
if (verifiedRows.length !== 27 || verifiedRows.some((row) => !row.is_active)) {
  throw new Error("operating staff verification did not return exactly 27 active rows");
}

console.log(JSON.stringify({
  targetProjectRef: projectRef,
  operatingStaffProvisioned: verifiedRows.length,
  existingUnlistedStaffDeleted: false,
  credentialVerifiersPrinted: false,
}, null, 2));
