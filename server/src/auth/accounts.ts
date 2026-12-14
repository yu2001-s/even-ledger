/**
 * Accounts and bearer tokens. The app signs in with Apple and gets a session
 * token; agents use OAuth through /mcp, or a personal access token the person
 * creates in the app. Only SHA-256 hashes of tokens are stored.
 */
import { createRemoteJWKSet, jwtVerify } from "jose";
import type { Env } from "../env.js";
import { ApiError } from "../domain/errors.js";
import { newId, now, randomToken, sha256Hex } from "../domain/util.js";

const APPLE_ISSUER = "https://appleid.apple.com";
const appleKeys = createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys"));

export const SESSION_PREFIX = "even_sess_";
export const PAT_PREFIX = "even_pat_";

export interface TokenOwner {
  tokenId: string;
  userId: string;
  kind: "session" | "pat";
  label: string | null;
}

/** Verify a Sign in with Apple identity token from the app. */
export async function verifyAppleToken(env: Env, identityToken: string): Promise<{ sub: string; email: string | null }> {
  try {
    const { payload } = await jwtVerify(identityToken, appleKeys, {
      issuer: APPLE_ISSUER,
      audience: env.APPLE_BUNDLE_ID,
    });
    if (typeof payload.sub !== "string" || !payload.sub) throw new Error("no subject");
    return { sub: payload.sub, email: typeof payload.email === "string" ? payload.email : null };
  } catch {
    throw new ApiError(401, "invalid_apple_token", "Sign in with Apple could not be verified. Try again.");
  }
}

/** Find the account for an external identity, creating it (with a personal ledger) on first sign-in. */
export async function findOrCreateUser(
  env: Env,
  identity: { subject: string; email: string | null; name?: string | null }
): Promise<string> {
  const existing = await env.DB.prepare("SELECT id FROM users WHERE apple_sub = ?").bind(identity.subject).first<{ id: string }>();
  if (existing) return existing.id;
  const userId = newId("usr");
  const groupId = newId("grp");
  const ts = now();
  const name = (identity.name ?? "").trim().slice(0, 60) || identity.email?.split("@")[0]?.slice(0, 60) || "Me";
  await env.DB.batch([
    env.DB.prepare(
      "INSERT INTO users (id, apple_sub, email, name, default_currency, personal_group_id, created_at, updated_at) VALUES (?, ?, ?, ?, 'TWD', ?, ?, ?)"
    ).bind(userId, identity.subject, identity.email, name, groupId, ts, ts),
    env.DB.prepare(
      "INSERT INTO groups (id, kind, name, emoji, default_currency, simplify_debts, created_by, created_at, updated_at) VALUES (?, 'personal', 'Personal', NULL, 'TWD', 1, ?, ?, ?)"
    ).bind(groupId, userId, ts, ts),
    env.DB.prepare("INSERT INTO members (id, group_id, user_id, name, position, created_at) VALUES (?, ?, ?, ?, 0, ?)").bind(
      newId("mem"),
      groupId,
      userId,
      name,
      ts
    ),
  ]);
  return userId;
}

export async function issueToken(env: Env, userId: string, kind: "session" | "pat", label: string | null) {
  const token = randomToken(kind === "session" ? SESSION_PREFIX : PAT_PREFIX);
  const id = newId(kind === "session" ? "ses" : "pat");
  const ts = now();
  await env.DB.prepare("INSERT INTO tokens (id, user_id, kind, token_hash, label, created_at) VALUES (?, ?, ?, ?, ?, ?)")
    .bind(id, userId, kind, await sha256Hex(token), label, ts)
    .run();
  return { id, token, created_at: ts };
}

/** Resolve a bearer token to its owner. Records use at most hourly to keep reads cheap. */
export async function authenticate(env: Env, token: string): Promise<TokenOwner | null> {
  if (!token.startsWith(SESSION_PREFIX) && !token.startsWith(PAT_PREFIX)) return null;
  const row = await env.DB.prepare("SELECT id, user_id, kind, label, last_used_at FROM tokens WHERE token_hash = ?")
    .bind(await sha256Hex(token))
    .first<{ id: string; user_id: string; kind: "session" | "pat"; label: string | null; last_used_at: string | null }>();
  if (!row) return null;
  const ts = now();
  if (!row.last_used_at || Date.parse(ts) - Date.parse(row.last_used_at) > 3_600_000) {
    await env.DB.prepare("UPDATE tokens SET last_used_at = ? WHERE id = ?").bind(ts, row.id).run();
  }
  return { tokenId: row.id, userId: row.user_id, kind: row.kind, label: row.label };
}

export async function revokeToken(env: Env, userId: string, tokenId: string): Promise<boolean> {
  const result = await env.DB.prepare("DELETE FROM tokens WHERE id = ? AND user_id = ?").bind(tokenId, userId).run();
  return result.meta.changes > 0;
}

/**
 * Delete an account. Shared history stays intact for everyone else: the
 * person's spots in shared groups become placeholders with the same name.
 * Their personal ledger, tokens and agent grants are deleted.
 */
export async function deleteAccount(env: Env, userId: string): Promise<void> {
  const user = await env.DB.prepare("SELECT personal_group_id FROM users WHERE id = ?")
    .bind(userId)
    .first<{ personal_group_id: string | null }>();
  if (!user) return;
  for (let cursor: string | undefined, first = true; first || cursor; first = false) {
    const page = await env.OAUTH_PROVIDER.listUserGrants(userId, { cursor });
    for (const grant of page.items) await env.OAUTH_PROVIDER.revokeGrant(grant.id, userId);
    cursor = page.cursor;
  }
  await env.DB.batch([
    env.DB.prepare("DELETE FROM groups WHERE id = ? AND kind = 'personal'").bind(user.personal_group_id),
    env.DB.prepare("UPDATE members SET user_id = NULL WHERE user_id = ?").bind(userId),
    env.DB.prepare("DELETE FROM users WHERE id = ?").bind(userId),
  ]);
}
