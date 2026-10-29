import { spawn } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

const root = resolve(import.meta.dirname, "..");
const demoEnv = resolve(root, ".env.demo.local");
if (!existsSync(demoEnv)) throw new Error("run npm run demo:prepare first");

function parse(path) {
  return Object.fromEntries(readFileSync(path, "utf8").split(/\r?\n/).flatMap((line) => {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) return [];
    const index = trimmed.indexOf("=");
    return index > 0 ? [[trimmed.slice(0, index), trimmed.slice(index + 1)]] : [];
  }));
}

const env = { ...process.env, ...parse(resolve(root, ".env.local")), ...parse(demoEnv) };
const child = spawn("npm", ["run", "dev"], { cwd: root, env, stdio: "inherit" });
child.on("exit", (code, signal) => process.exit(signal ? 1 : (code ?? 0)));
