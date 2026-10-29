import { execFileSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, isAbsolute, relative, resolve, sep } from "node:path";

const root = resolve(import.meta.dirname, "..");
const outputFlag = process.argv.indexOf("--output");
const outputArg = outputFlag >= 0 ? process.argv[outputFlag + 1] : undefined;
const initializeGit = process.argv.includes("--init-git");

if (!outputArg || !isAbsolute(outputArg)) {
  throw new Error("usage: npm run preview:export -- --output /absolute/new/path [--init-git]");
}

const output = resolve(outputArg);
const relativeOutput = relative(root, output);
if (!relativeOutput || (!relativeOutput.startsWith(`..${sep}`) && relativeOutput !== "..")) {
  throw new Error("preview export must be created outside the source repository");
}
if (existsSync(output)) throw new Error("preview export target already exists; refusing to overwrite it");

const status = execFileSync("git", ["status", "--porcelain"], { cwd: root, encoding: "utf8" });
if (status.trim()) throw new Error("source repository must be clean before creating a preview export");

const sourceCommit = execFileSync("git", ["rev-parse", "HEAD"], { cwd: root, encoding: "utf8" }).trim();
const tracked = execFileSync("git", ["ls-files", "-z"], { cwd: root })
  .toString("utf8")
  .split("\0")
  .filter(Boolean);

const excludedTrackedPaths = new Set(["supabase/seed.sql"]);
mkdirSync(output, { recursive: false, mode: 0o700 });

for (const path of tracked) {
  if (excludedTrackedPaths.has(path)) continue;
  const destination = resolve(output, path);
  mkdirSync(dirname(destination), { recursive: true });
  cpSync(resolve(root, path), destination, { preserveTimestamps: true });
}

const outputConfigPath = resolve(output, "supabase/config.toml");
const outputConfig = readFileSync(outputConfigPath, "utf8");
const previewConfig = outputConfig.replace(
  'sql_paths = ["./seed.sql"]',
  'sql_paths = ["./seed.preview.sql"]',
);
if (previewConfig === outputConfig) throw new Error("failed to select the non-identifying Preview seed");
writeFileSync(outputConfigPath, previewConfig, { mode: 0o644 });

const operatingSeed = readFileSync(resolve(root, "supabase/seed.sql"), "utf8");
const staffBlock = operatingSeed.match(/insert into public\.staff[\s\S]*?on conflict \(id\) do update set[\s\S]*?updated_at = now\(\);/i)?.[0];
if (!staffBlock) throw new Error("could not identify the operating staff Seed block");

const sensitiveFingerprints = [];
const rowPattern = /\('[0-9a-f-]{36}',\s*'([^']+)',\s*'([0-9a-f]{64})',\s*'(\$2[aby]\$[^']+)'\)/g;
for (const match of staffBlock.matchAll(rowPattern)) {
  sensitiveFingerprints.push(match[1], match[2], match[3]);
}
if (sensitiveFingerprints.length !== 81) {
  throw new Error("unexpected operating staff fingerprint count; export stopped for review");
}

const exampleValues = new Map(readFileSync(resolve(root, ".env.example"), "utf8")
  .split(/\r?\n/)
  .flatMap((line) => {
    const index = line.indexOf("=");
    if (index < 1 || line.trimStart().startsWith("#")) return [];
    return [[line.slice(0, index), line.slice(index + 1)]];
  }));

for (const localEnvPath of [".env.local", ".env.demo.local"]) {
  const absolute = resolve(root, localEnvPath);
  if (!existsSync(absolute)) continue;
  for (const line of readFileSync(absolute, "utf8").split(/\r?\n/)) {
    const index = line.indexOf("=");
    if (index < 1 || line.trimStart().startsWith("#")) continue;
    const name = line.slice(0, index);
    if (!new Set([
      "SUPABASE_SECRET_KEY",
      "STAFF_SHARED_ACCESS_CODE",
      "LOGIN_RATE_LIMIT_PEPPER",
      "DEMO_ADMIN_PASSWORD",
      "DEMO_STAFF_PERSONAL_CODE",
    ]).has(name)) continue;
    const value = line.slice(index + 1);
    if (value === exampleValues.get(name)) continue;
    if (value.length >= 8) sensitiveFingerprints.push(value);
  }
}

const exportedFiles = execFileSync("find", [output, "-type", "f", "-print0"])
  .toString("utf8")
  .split("\0")
  .filter(Boolean);
const violations = [];
const secretPatterns = [
  /sb_secret_[A-Za-z0-9_-]{12,}/,
  /postgres(?:ql)?:\/\/[^\s:@]+:[^\s@]+@/,
  /eyJ[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{20,}\.[A-Za-z0-9_-]{10,}/,
];

for (const file of exportedFiles) {
  const content = readFileSync(file);
  if (content.includes(0)) continue;
  const text = content.toString("utf8");
  if (sensitiveFingerprints.some((fingerprint) => fingerprint && text.includes(fingerprint))) {
    violations.push(`${relative(output, file)}: operating/local fingerprint`);
  }
  if (secretPatterns.some((pattern) => pattern.test(text))) {
    violations.push(`${relative(output, file)}: secret-shaped value`);
  }
}

if (violations.length > 0) {
  throw new Error(`preview export security scan failed:\n${violations.join("\n")}`);
}

writeFileSync(resolve(output, "PREVIEW_SOURCE_MANIFEST.md"), [
  "# Sanitized Preview source",
  "",
  `Source commit: \`${sourceCommit}\``,
  "",
  "- Created from tracked files only; the original Git history is not included.",
  "- `supabase/seed.sql` (operating staff Seed) is excluded.",
  "- `supabase/seed.preview.sql` is selected in `supabase/config.toml`.",
  "- Local env files, demo credentials, backups, sessions, build output, and `.git` are not copied.",
  "- The export passed exact operating-staff/local-secret fingerprint and secret-shape scans.",
  "",
].join("\n"), { mode: 0o644 });

if (initializeGit) {
  execFileSync("git", ["init", "-b", "main"], { cwd: output, stdio: "ignore" });
  execFileSync("git", ["add", "--all"], { cwd: output, stdio: "ignore" });
  execFileSync("git", [
    "-c", "user.name=Preview Source Export",
    "-c", "user.email=preview-export@invalid.local",
    "commit", "-m", "Initial sanitized preview source",
  ], { cwd: output, stdio: "ignore" });
}

console.log(JSON.stringify({
  output,
  sourceCommit,
  trackedFilesCopied: tracked.length - excludedTrackedPaths.size,
  excludedTrackedPaths: [...excludedTrackedPaths],
  initializedCleanGitHistory: initializeGit,
  securityScanPassed: true,
}, null, 2));
