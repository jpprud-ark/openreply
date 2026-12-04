#!/usr/bin/env node
// Small .env helper for scripts/local-up.sh. No dependencies, so it runs before
// `npm ci` has.
//
//   node scripts/local/env.mjs ensure        create .env from .env.example with
//                                            fresh secrets and local defaults,
//                                            or add missing local keys to an
//                                            existing one (never overwrites)
//   node scripts/local/env.mjs get KEY       print one value
//   node scripts/local/env.mjs set KEY VALUE replace (or append) one value
//
// Secrets are only ever written to .env, never printed.

import { randomBytes } from "node:crypto";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..", "..");
const envPath = join(root, ".env");
const examplePath = join(root, ".env.example");

const hex = (bytes) => randomBytes(bytes).toString("hex");

// Values that make a fresh local copy work out of the box. Ports avoid the
// usual 5432/6379, which are often taken by a native install.
const LOCAL_DEFAULTS = {
  NEXTAUTH_URL: "http://localhost:3000",
  DATABASE_URL: "postgresql://postgres:postgres@localhost:55432/openreply",
  REDIS_URL: "redis://localhost:56379",
  POSTGRES_HOST_PORT: "55432",
  REDIS_HOST_PORT: "56379",
  WEB_PORT: "3000",
  // quick: free trycloudflare.com URL, new on every start.
  // named: your own Cloudflare tunnel with a fixed URL (CLOUDFLARE_TUNNEL_TOKEN
  //        and LOCAL_PUBLIC_URL). none: no tunnel, localhost only.
  LOCAL_TUNNEL: "quick",
  LOCAL_PUBLIC_URL: "",
  CLOUDFLARE_TUNNEL_TOKEN: "",
  // No email service locally: the magic link is printed to .local/logs/web.log.
  LOCAL_MAGIC_LINK_CONSOLE: "true",
  RESEND_API_KEY: "",
};

// Filled with fresh random values when .env is created.
const SECRETS = {
  NEXTAUTH_SECRET: () => hex(32),
  CRON_SECRET: () => hex(32),
  ENCRYPTION_KEY: () => hex(32),
  WEBHOOK_VERIFY_TOKEN: () => hex(16),
};

// Meta values stay empty until the app exists: an empty value is reported as
// missing by the app instead of being sent to Meta as a placeholder.
const META_BLANKS = [
  "INSTAGRAM_APP_ID",
  "INSTAGRAM_APP_SECRET",
  "FACEBOOK_APP_SECRET",
];

function parse(text) {
  const map = new Map();
  for (const line of text.split(/\r?\n/)) {
    const match = /^\s*([A-Za-z_][A-Za-z0-9_]*)=(.*)$/.exec(line);
    if (match) map.set(match[1], unquote(match[2]));
  }
  return map;
}

function unquote(value) {
  const v = value.trim();
  if (
    v.length >= 2 &&
    ((v.startsWith('"') && v.endsWith('"')) ||
      (v.startsWith("'") && v.endsWith("'")))
  ) {
    return v.slice(1, -1);
  }
  return v;
}

function setValue(text, key, value) {
  const line = `${key}=${value}`;
  const pattern = new RegExp(`^\\s*${key}=.*$`, "m");
  if (pattern.test(text)) return text.replace(pattern, line);
  return `${text.replace(/\n*$/, "\n")}${line}\n`;
}

function ensure() {
  if (!existsSync(envPath)) {
    let text = readFileSync(examplePath, "utf8");
    for (const [key, make] of Object.entries(SECRETS)) {
      text = setValue(text, key, make());
    }
    for (const key of META_BLANKS) text = setValue(text, key, "");
    text = text.replace(/\n*$/, "\n");
    text += "\n# Local run (scripts/local-up.sh)\n";
    for (const [key, value] of Object.entries(LOCAL_DEFAULTS)) {
      text = setValue(text, key, value);
    }
    writeFileSync(envPath, text, { mode: 0o600 });
    console.log("[env] .env created with fresh secrets (not printed).");
    return;
  }

  let text = readFileSync(envPath, "utf8");
  const current = parse(text);
  const added = [];
  for (const [key, value] of Object.entries(LOCAL_DEFAULTS)) {
    if (!current.has(key)) {
      text = setValue(text, key, value);
      added.push(key);
    }
  }
  for (const [key, make] of Object.entries(SECRETS)) {
    if (!current.get(key)) {
      text = setValue(text, key, make());
      added.push(key);
    }
  }
  if (added.length > 0) {
    writeFileSync(envPath, text);
    console.log(`[env] added to .env: ${added.join(", ")}`);
  }
  const placeholders = [...current.entries()]
    .filter(([key, value]) => key in SECRETS && /replace-with|0123456789abcdef0123/.test(value))
    .map(([key]) => key);
  if (placeholders.length > 0) {
    console.warn(
      `[env] WARNING: ${placeholders.join(", ")} still hold the example value. ` +
        "Replace them with random values (changing ENCRYPTION_KEY later disconnects connected accounts)."
    );
  }
}

const [command, key, ...rest] = process.argv.slice(2);
if (command === "ensure") {
  ensure();
} else if (command === "get" && key) {
  const value = existsSync(envPath) ? parse(readFileSync(envPath, "utf8")).get(key) : undefined;
  process.stdout.write(value ?? "");
} else if (command === "set" && key) {
  const text = existsSync(envPath) ? readFileSync(envPath, "utf8") : "";
  writeFileSync(envPath, setValue(text, key, rest.join(" ")));
} else {
  console.error("usage: env.mjs ensure | get KEY | set KEY VALUE");
  process.exit(2);
}
