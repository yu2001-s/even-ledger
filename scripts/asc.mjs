#!/usr/bin/env node
/**
 * Minimal App Store Connect API client for Even's TestFlight setup.
 * Reads the API key from ~/.appstoreconnect/config.json ({apiKeyId, issuerId, privateKeyPath}).
 *
 *   node scripts/asc.mjs GET /v1/apps "filter[bundleId]=com.example.even"
 *   node scripts/asc.mjs POST /v1/betaGroups @body.json
 */
import { createSign } from "node:crypto";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const config = JSON.parse(readFileSync(join(homedir(), ".appstoreconnect/config.json"), "utf8"));
const keyPath = config.privateKeyPath.replace(/^~/, homedir());

export function token() {
  const now = Math.floor(Date.now() / 1000);
  const b64 = (v) => Buffer.from(JSON.stringify(v)).toString("base64url");
  const head = b64({ alg: "ES256", kid: config.apiKeyId, typ: "JWT" });
  const body = b64({ iss: config.issuerId, iat: now, exp: now + 15 * 60, aud: "appstoreconnect-v1" });
  const sign = createSign("SHA256");
  sign.update(`${head}.${body}`);
  const sig = sign.sign({ key: readFileSync(keyPath), dsaEncoding: "ieee-p1363" }).toString("base64url");
  return `${head}.${body}.${sig}`;
}

export async function asc(method, path, body) {
  const res = await fetch(`https://api.appstoreconnect.apple.com${path}`, {
    method,
    headers: { Authorization: `Bearer ${token()}`, ...(body ? { "Content-Type": "application/json" } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  return { status: res.status, json: text ? JSON.parse(text) : null };
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [method = "GET", path = "/v1/apps", query = ""] = process.argv.slice(2);
  const body = query.startsWith("@") ? JSON.parse(readFileSync(query.slice(1), "utf8")) : undefined;
  const url = body || !query ? path : `${path}?${query}`;
  const { status, json } = await asc(method, url, body);
  console.log(status);
  console.log(JSON.stringify(json, null, 1));
}
