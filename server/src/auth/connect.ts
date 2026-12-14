/**
 * Approving an agent from the phone. /authorize records a pending connection
 * and waits; the app finds it by the link's ID or the code on the page, shows
 * who is asking, and approves or denies it for the signed-in person.
 */
import type { ConsentDescription } from "@cloudflare/workers-oauth-provider";
import type { Env } from "../env.js";
import { ApiError, notFound } from "../domain/errors.js";
import { newCode, newId, now, sha256Hex } from "../domain/util.js";

const TTL_MS = 10 * 60 * 1000;

export interface Connection {
  id: string;
  code: string;
  client_name: string;
  client_domain: string | null;
  redirect_host: string;
  redirect_is_loopback: boolean;
  status: "pending" | "approved" | "denied";
  user_id: string | null;
  expires_at: string;
}

interface ConnectionRow extends Omit<Connection, "redirect_is_loopback"> {
  handle_hash: string;
  redirect_is_loopback: number;
}

function view(row: ConnectionRow): Connection {
  return {
    id: row.id,
    code: row.code,
    client_name: row.client_name,
    client_domain: row.client_domain,
    redirect_host: row.redirect_host,
    redirect_is_loopback: row.redirect_is_loopback === 1,
    status: row.status,
    user_id: row.user_id,
    expires_at: row.expires_at,
  };
}

/** "K7QM3XPD" → "K7QM-3XPD". */
export function formatCode(code: string): string {
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

export async function createConnection(env: Env, details: ConsentDescription, handle: string): Promise<Connection> {
  const ts = now();
  const row: ConnectionRow = {
    id: newId("con"),
    code: newCode(8),
    handle_hash: await sha256Hex(handle),
    client_name: details.clientName.slice(0, 120),
    client_domain: details.clientDomain ?? null,
    redirect_host: details.redirectHost.slice(0, 255),
    redirect_is_loopback: details.redirectIsLoopback ? 1 : 0,
    status: "pending",
    user_id: null,
    expires_at: new Date(Date.parse(ts) + TTL_MS).toISOString(),
  };
  await env.DB.batch([
    env.DB.prepare("DELETE FROM agent_connections WHERE expires_at < ?").bind(ts),
    env.DB.prepare(
      `INSERT INTO agent_connections (id, code, handle_hash, client_name, client_domain, redirect_host, redirect_is_loopback, status, created_at, expires_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?)`
    ).bind(
      row.id,
      row.code,
      row.handle_hash,
      row.client_name,
      row.client_domain,
      row.redirect_host,
      row.redirect_is_loopback,
      ts,
      row.expires_at
    ),
  ]);
  return view(row);
}

/** A live connection by its ID or its typed code (dashes, spaces and case ignored). */
export async function findConnection(env: Env, ref: string): Promise<Connection | null> {
  const code = ref.toUpperCase().replace(/[^A-Z0-9]/g, "");
  const row = await env.DB.prepare("SELECT * FROM agent_connections WHERE (id = ? OR code = ?) AND expires_at > ?")
    .bind(ref, code, now())
    .first<ConnectionRow>();
  return row ? view(row) : null;
}

export async function decideConnection(env: Env, id: string, userId: string, decision: "approved" | "denied"): Promise<void> {
  const result = await env.DB.prepare(
    "UPDATE agent_connections SET status = ?, user_id = ? WHERE id = ? AND status = 'pending' AND expires_at > ?"
  )
    .bind(decision, userId, id, now())
    .run();
  if (!result.meta.changes) {
    const existing = await findConnection(env, id);
    if (!existing) throw notFound("Connection request");
    throw new ApiError(409, "already_decided", "This request was already answered.");
  }
}

/** The approved connection for this consent handle, removed so it can be used once. */
export async function takeApproved(env: Env, id: string, handle: string): Promise<Connection | null> {
  const row = await env.DB.prepare("DELETE FROM agent_connections WHERE id = ? AND handle_hash = ? AND status = 'approved' AND expires_at > ? RETURNING *")
    .bind(id, await sha256Hex(handle), now())
    .first<ConnectionRow>();
  return row ? view(row) : null;
}
