import type { Lang } from "../env.js";
import { ApiError } from "./errors.js";

const ID_ALPHABET = "0123456789abcdefghjkmnpqrstvwxyz";

/** A random 20-character ID with a type prefix: usr_…, grp_…, mem_…, exp_…, act_…. */
export function newId(prefix: string): string {
  const bytes = crypto.getRandomValues(new Uint8Array(20));
  let id = "";
  for (const byte of bytes) id += ID_ALPHABET[byte & 31];
  return `${prefix}_${id}`;
}

/** Unambiguous uppercase characters for codes people read and type. */
const CODE_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

export function newCode(length: number): string {
  const bytes = crypto.getRandomValues(new Uint8Array(length));
  let code = "";
  for (const byte of bytes) code += CODE_ALPHABET[byte & 31];
  return code;
}

export function now(): string {
  return new Date().toISOString();
}

export function addDays(iso: string, days: number): string {
  return new Date(Date.parse(iso) + days * 86_400_000).toISOString();
}

/** Today's date (YYYY-MM-DD) in a time zone, falling back to Taipei for unknown zones. */
export function today(timeZone: string): string {
  try {
    return new Intl.DateTimeFormat("en-CA", { timeZone, year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
  } catch {
    return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Taipei", year: "numeric", month: "2-digit", day: "2-digit" }).format(
      new Date()
    );
  }
}

export function isDate(value: string): boolean {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(value)) return false;
  const date = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(date.getTime()) && date.toISOString().startsWith(value);
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export function randomToken(prefix: string): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const b64 = btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  return `${prefix}${b64}`;
}

/** Pick a language from an Accept-Language header. */
export function langFrom(header: string | null | undefined): Lang {
  for (const part of (header ?? "").split(",")) {
    const tag = part.split(";")[0].trim().toLowerCase();
    if (!tag) continue;
    if (tag.startsWith("zh")) {
      if (tag.includes("hans") || tag === "zh-cn" || tag === "zh-sg") return "zh-Hans";
      return "zh-Hant";
    }
    if (tag.startsWith("en")) return "en";
  }
  return "en";
}

export function cleanText(value: unknown, field: string, max: number, options: { allowEmpty?: boolean } = {}): string {
  const text = String(value ?? "")
    .replace(/[\u0000-\u001f\u007f]/g, " ")
    .trim();
  if (!text && !options.allowEmpty) throw new ApiError(400, "invalid_field", `${field} must not be empty.`);
  if (text.length > max) throw new ApiError(400, "invalid_field", `${field} must be at most ${max} characters.`);
  return text;
}
