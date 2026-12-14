/**
 * REST API for the iOS app (and for agents holding a personal access token).
 * See docs/DESIGN.md for the contract.
 */
import { Hono, type Context } from "hono";
import type { ContentfulStatusCode } from "hono/utils/http-status";
import type { Actor, Env } from "../env.js";
import {
  authenticate,
  deleteAccount,
  findOrCreateUser,
  issueToken,
  revokeToken,
  verifyAppleToken,
  type TokenOwner,
} from "../auth/accounts.js";
import { decideConnection, findConnection } from "../auth/connect.js";
import { ApiError, notFound } from "../domain/errors.js";
import { Ledger, type ExpenseInput, type PaymentInput } from "../domain/ledger.js";
import { cleanText, langFrom } from "../domain/util.js";

type App = { Bindings: Env; Variables: { owner: TokenOwner; ledger: Ledger } };

export function actorFor(owner: TokenOwner, request: { header(name: string): string | undefined }): Actor {
  return {
    userId: owner.userId,
    via: owner.kind === "pat" ? "agent" : "app",
    agentName: owner.kind === "pat" ? owner.label || "Agent" : null,
    timeZone: request.header("x-timezone") || "Asia/Taipei",
    lang: langFrom(request.header("accept-language")),
  };
}

async function body(c: Context): Promise<Record<string, unknown>> {
  if (!c.req.header("content-type")?.includes("application/json")) return {};
  try {
    const value = await c.req.json();
    if (value && typeof value === "object" && !Array.isArray(value)) return value as Record<string, unknown>;
  } catch {
    // fall through
  }
  throw new ApiError(400, "invalid_json", "The request body must be a JSON object.");
}

function bearer(c: Context): string {
  const header = c.req.header("authorization") ?? "";
  return header.toLowerCase().startsWith("bearer ") ? header.slice(7).trim() : "";
}

export const api = new Hono<App>().basePath("/v1");

api.onError((error, c) => {
  if (error instanceof ApiError) {
    return c.json({ error: { code: error.code, message: error.message } }, error.status as ContentfulStatusCode);
  }
  console.error(error);
  return c.json({ error: { code: "internal", message: "Something went wrong on our side." } }, 500);
});

api.notFound((c) => c.json({ error: { code: "not_found", message: "No such endpoint." } }, 404));

// ----- sign-in (no token yet) ------------------------------------------------

api.post("/auth/apple", async (c) => {
  const input = await body(c);
  const identityToken = String(input.identity_token ?? "");
  if (!identityToken) throw new ApiError(400, "invalid_field", "identity_token is required.");
  const identity = await verifyAppleToken(c.env, identityToken);
  const userId = await findOrCreateUser(c.env, {
    subject: identity.sub,
    email: identity.email,
    name: typeof input.name === "string" ? input.name : null,
  });
  const { token } = await issueToken(c.env, userId, "session", null);
  const ledger = new Ledger(c.env, actorFor({ tokenId: "", userId, kind: "session", label: null }, c.req));
  return c.json({ token, user: await ledger.me() });
});

api.post("/auth/dev", async (c) => {
  if (c.env.DEV_LOGIN !== "1") throw notFound("Endpoint");
  const input = await body(c);
  const name = cleanText(input.name, "name", 60);
  const userId = await findOrCreateUser(c.env, { subject: `dev:${name.toLowerCase()}`, email: null, name });
  const { token } = await issueToken(c.env, userId, "session", null);
  const ledger = new Ledger(c.env, actorFor({ tokenId: "", userId, kind: "session", label: null }, c.req));
  return c.json({ token, user: await ledger.me() });
});

// ----- everything else needs a token -------------------------------------------

api.use("*", async (c, next) => {
  const owner = await authenticate(c.env, bearer(c));
  if (!owner) throw new ApiError(401, "unauthorized", "Sign in again.");
  c.set("owner", owner);
  c.set("ledger", new Ledger(c.env, actorFor(owner, c.req)));
  await next();
});

api.post("/auth/signout", async (c) => {
  const owner = c.get("owner");
  await revokeToken(c.env, owner.userId, owner.tokenId);
  return c.body(null, 204);
});

api.get("/me", async (c) => c.json(await c.get("ledger").me()));
api.patch("/me", async (c) => c.json(await c.get("ledger").updateMe(await body(c))));
api.delete("/me", async (c) => {
  if (c.get("owner").kind !== "session") throw new ApiError(403, "app_only", "Only the app can delete an account.");
  await deleteAccount(c.env, c.get("owner").userId);
  return c.body(null, 204);
});

// ----- groups ------------------------------------------------------------------

api.get("/groups", async (c) => c.json({ groups: await c.get("ledger").listGroups() }));
api.post("/groups", async (c) => {
  const input = await body(c);
  return c.json(
    await c.get("ledger").createGroup({
      name: input.name,
      emoji: input.emoji,
      default_currency: input.default_currency,
      members: Array.isArray(input.members) ? input.members : [],
    }),
    201
  );
});
api.get("/groups/:id", async (c) => c.json(await c.get("ledger").getGroup(c.req.param("id"))));
api.patch("/groups/:id", async (c) => c.json(await c.get("ledger").updateGroup(c.req.param("id"), await body(c))));
api.delete("/groups/:id", async (c) => {
  await c.get("ledger").archiveGroup(c.req.param("id"));
  return c.body(null, 204);
});
api.post("/groups/:id/members", async (c) =>
  c.json(await c.get("ledger").addMember(c.req.param("id"), (await body(c)).name), 201)
);
api.patch("/groups/:id/members/:mid", async (c) =>
  c.json(await c.get("ledger").renameMember(c.req.param("id"), c.req.param("mid"), (await body(c)).name))
);
api.delete("/groups/:id/members/:mid", async (c) => {
  await c.get("ledger").removeMember(c.req.param("id"), c.req.param("mid"));
  return c.body(null, 204);
});
api.post("/groups/:id/leave", async (c) => {
  await c.get("ledger").leaveGroup(c.req.param("id"));
  return c.body(null, 204);
});
api.post("/groups/:id/invites", async (c) => {
  const input = await body(c);
  const memberId = typeof input.member_id === "string" ? input.member_id : null;
  return c.json(await c.get("ledger").createInvite(c.req.param("id"), memberId), 201);
});
api.get("/invites/:code", async (c) => c.json(await c.get("ledger").previewInvite(c.req.param("code"))));
api.post("/invites/:code/accept", async (c) => {
  const input = await body(c);
  const memberId = typeof input.member_id === "string" ? input.member_id : null;
  return c.json(await c.get("ledger").acceptInvite(c.req.param("code"), memberId));
});

// ----- expenses ----------------------------------------------------------------

api.get("/groups/:id/expenses", async (c) =>
  c.json(
    await c.get("ledger").listExpenses(c.req.param("id"), {
      limit: Number(c.req.query("limit") ?? 50),
      before: c.req.query("before"),
      q: c.req.query("q"),
      category: c.req.query("category"),
      from: c.req.query("from"),
      to: c.req.query("to"),
    })
  )
);
api.post("/groups/:id/expenses", async (c) =>
  c.json(await c.get("ledger").createExpense(c.req.param("id"), (await body(c)) as ExpenseInput), 201)
);
api.get("/expenses/:id", async (c) => c.json(await c.get("ledger").getExpense(c.req.param("id"))));
api.patch("/expenses/:id", async (c) =>
  c.json(await c.get("ledger").updateExpense(c.req.param("id"), (await body(c)) as ExpenseInput))
);
api.delete("/expenses/:id", async (c) => {
  await c.get("ledger").deleteExpense(c.req.param("id"));
  return c.body(null, 204);
});
api.post("/groups/:id/payments", async (c) => {
  const input = await body(c);
  const payment: PaymentInput = {
    from_member_id: String(input.from_member_id ?? ""),
    to_member_id: String(input.to_member_id ?? ""),
    amount: input.amount,
    currency: input.currency,
    rate: input.rate,
    date: input.date,
    note: input.note,
  };
  return c.json(await c.get("ledger").recordPayment(c.req.param("id"), payment), 201);
});
api.get("/rates", async (c) =>
  c.json(await c.get("ledger").marketRate(c.req.query("from"), c.req.query("to"), c.req.query("date")))
);

// ----- activity and stats --------------------------------------------------------

api.get("/activity", async (c) =>
  c.json(
    await c.get("ledger").listActivity({
      limit: Number(c.req.query("limit") ?? 50),
      before: c.req.query("before"),
      group_id: c.req.query("group_id"),
    })
  )
);
api.get("/stats/spending", async (c) =>
  c.json(
    await c.get("ledger").spending({
      from: c.req.query("from"),
      to: c.req.query("to"),
      currency: c.req.query("currency"),
      group_id: c.req.query("group_id"),
      scope: c.req.query("scope"),
    })
  )
);

// ----- agents ------------------------------------------------------------------

api.get("/agents", async (c) => {
  const userId = c.get("owner").userId;
  const grants = [];
  for (let cursor: string | undefined, first = true; first || cursor; first = false) {
    const page = await c.env.OAUTH_PROVIDER.listUserGrants(userId, { cursor });
    grants.push(...page.items);
    cursor = page.cursor;
  }
  const { results: tokens } = await c.env.DB.prepare(
    "SELECT id, label, created_at, last_used_at FROM tokens WHERE user_id = ? AND kind = 'pat' ORDER BY created_at DESC"
  )
    .bind(userId)
    .all<{ id: string; label: string | null; created_at: string; last_used_at: string | null }>();
  return c.json({
    grants: await Promise.all(
      grants.map(async (grant) => ({
        id: grant.id,
        client_name:
          (grant.metadata as { clientName?: string } | null)?.clientName ??
          (await c.env.OAUTH_PROVIDER.lookupClient(grant.clientId))?.clientName ??
          "Agent",
        created_at: new Date(grant.createdAt * 1000).toISOString(),
        scope: grant.scope,
      }))
    ),
    tokens: tokens.map((t) => ({ ...t, label: t.label ?? "Agent" })),
  });
});

api.post("/agents/tokens", async (c) => {
  const owner = c.get("owner");
  if (owner.kind !== "session") throw new ApiError(403, "app_only", "Create access tokens in the app.");
  const label = cleanText((await body(c)).label, "label", 60);
  const issued = await issueToken(c.env, owner.userId, "pat", label);
  return c.json({ id: issued.id, label, token: issued.token, created_at: issued.created_at }, 201);
});

api.delete("/agents/tokens/:id", async (c) => {
  if (!(await revokeToken(c.env, c.get("owner").userId, c.req.param("id")))) throw notFound("Token");
  return c.body(null, 204);
});

api.delete("/agents/grants/:id", async (c) => {
  await c.env.OAUTH_PROVIDER.revokeGrant(c.req.param("id"), c.get("owner").userId);
  return c.body(null, 204);
});

api.get("/agent-connect/:ref", async (c) => {
  const connection = await findConnection(c.env, c.req.param("ref"));
  if (!connection) throw new ApiError(404, "not_found", "No waiting agent has that code. Codes last 10 minutes.");
  return c.json({
    id: connection.id,
    client_name: connection.client_name,
    client_domain: connection.client_domain,
    redirect_host: connection.redirect_host,
    redirect_is_loopback: connection.redirect_is_loopback,
    status: connection.status,
    expires_at: connection.expires_at,
  });
});

for (const [path, decision] of [
  ["/agent-connect/:id/approve", "approved"],
  ["/agent-connect/:id/deny", "denied"],
] as const) {
  api.post(path, async (c) => {
    const owner = c.get("owner");
    if (owner.kind !== "session") throw new ApiError(403, "app_only", "Approve agents in the app.");
    await decideConnection(c.env, c.req.param("id"), owner.userId, decision);
    return c.body(null, 204);
  });
}
