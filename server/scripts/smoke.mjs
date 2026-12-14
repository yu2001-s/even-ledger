#!/usr/bin/env node
/**
 * End-to-end check against a running Worker with DEV_LOGIN=1 (wrangler dev):
 *   node scripts/smoke.mjs [base-url]
 * Two people share a group, split costs every way and in several currencies,
 * settle up, and an agent connects both with a personal access token and
 * through the full OAuth flow, approved the way the app approves it. Needs
 * the network for market exchange rates.
 */
import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";

const BASE = process.argv[2] ?? "http://localhost:8787";
const run = randomBytes(3).toString("hex");

async function call(token, method, path, body, headers = {}) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: {
      ...(token ? { Authorization: `Bearer ${token}` } : {}),
      ...(body ? { "Content-Type": "application/json" } : {}),
      ...headers,
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  const json = text ? JSON.parse(text) : null;
  if (!res.ok) {
    const error = new Error(`${method} ${path} → ${res.status} ${text}`);
    error.status = res.status;
    error.body = json;
    throw error;
  }
  return json;
}

async function rejects(promise, status, code) {
  try {
    await promise;
  } catch (error) {
    assert.equal(error.status, status, error.message);
    if (code) assert.equal(error.body?.error?.code, code, error.message);
    return;
  }
  assert.fail(`expected ${status} ${code ?? ""}`);
}

let mcpId = 0;
async function mcp(token, method, params) {
  const res = await fetch(`${BASE}/mcp`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      "Content-Type": "application/json",
      Accept: "application/json, text/event-stream",
      "MCP-Protocol-Version": "2025-06-18",
    },
    body: JSON.stringify({ jsonrpc: "2.0", id: ++mcpId, method, params }),
  });
  const text = await res.text();
  assert.equal(res.status, 200, text);
  const json = JSON.parse(text);
  assert.ok(!json.error, text);
  return json.result;
}

async function tool(token, name, args = {}) {
  const result = await mcp(token, "tools/call", { name, arguments: args });
  assert.ok(!result.isError, `${name}: ${result.content?.[0]?.text}`);
  return JSON.parse(result.content[0].text);
}

const step = (name) => console.log(`✓ ${name}`);

// ----- people --------------------------------------------------------------
const alice = await call(null, "POST", "/v1/auth/dev", { name: `Alice ${run}` });
const bob = await call(null, "POST", "/v1/auth/dev", { name: `Bob ${run}` });
const A = alice.token;
const B = bob.token;
assert.ok(alice.user.personal_group_id);
assert.equal(alice.user.default_currency, "TWD");
await rejects(call(null, "GET", "/v1/me"), 401, "unauthorized");
step("dev sign-in, personal ledger, auth required");

// ----- a shared group ----------------------------------------------------------
const trip = await call(A, "POST", "/v1/groups", { name: "Japan trip", emoji: "🗾", default_currency: "JPY", members: ["Mom"] });
const aliceM = trip.members.find((m) => m.is_me);
const mom = trip.members.find((m) => m.name === "Mom");
assert.equal(trip.members.length, 2);
assert.equal(mom.user_id, null);
assert.equal(mom.active, true);

const ramen = await call(A, "POST", `/v1/groups/${trip.id}/expenses`, {
  description: "Ramen",
  amount: "9000",
  category: "food",
});
assert.equal(ramen.currency, "JPY");
assert.deepEqual(
  ramen.split.lines.map((l) => l.amount),
  ["4500", "4500"]
);
assert.equal(ramen.my_share, "4500");
assert.equal(ramen.my_net, "4500");
assert.equal(ramen.created_by.via, "app");
await rejects(call(A, "POST", `/v1/groups/${trip.id}/expenses`, { description: "x", amount: "10.5" }), 400, "invalid_amount");
await rejects(call(B, "GET", `/v1/groups/${trip.id}`), 404, "not_found");
step("group with placeholder, equal split, validation, privacy");

// ----- invite Bob ----------------------------------------------------------------
const invite = await call(A, "POST", `/v1/groups/${trip.id}/invites`, {});
assert.match(invite.url, /\/join\/[A-Z0-9]{10}$/);
const preview = await call(B, "GET", `/v1/invites/${invite.code}`);
assert.equal(preview.group.name, "Japan trip");
assert.equal(preview.already_member, false);
assert.deepEqual(
  preview.claimable.map((m) => m.name),
  ["Mom"]
);
const joined = await call(B, "POST", `/v1/invites/${invite.code}/accept`, {});
const bobM = joined.members.find((m) => m.is_me);
assert.equal(joined.members.length, 3);
const joinPage = await fetch(`${BASE}/join/${invite.code}`, { headers: { "Accept-Language": "zh-TW" } }).then((r) => r.text());
assert.match(joinPage, /邀請你加入「🗾 Japan trip」/);
step("invite link, preview, join, localized join page");

// ----- more splits -------------------------------------------------------------
const taxi = await call(B, "POST", `/v1/groups/${trip.id}/expenses`, {
  description: "Taxi",
  amount: "3000",
  category: "transport",
  split: {
    method: "shares",
    lines: [
      { member_id: aliceM.id, value: "2" },
      { member_id: bobM.id, value: "1" },
    ],
  },
});
assert.deepEqual(
  taxi.split.lines.map((l) => [l.amount, l.value]),
  [
    ["2000", "2"],
    ["1000", "1"],
  ]
);
await rejects(
  call(B, "POST", `/v1/groups/${trip.id}/expenses`, {
    description: "Bad",
    amount: "100",
    split: { method: "percent", lines: [{ member_id: aliceM.id, value: "60" }] },
  }),
  400,
  "split_mismatch"
);
let group = await call(A, "GET", `/v1/groups/${trip.id}`);
const bal = (id) => group.balances.find((b) => b.member_id === id).balance;
assert.deepEqual(bal(aliceM.id), [{ currency: "JPY", amount: "2500" }]);
assert.deepEqual(bal(mom.id), [{ currency: "JPY", amount: "-4500" }]);
assert.deepEqual(bal(bobM.id), [{ currency: "JPY", amount: "2000" }]);
assert.deepEqual(
  group.settlements.map((s) => [s.from_member_id, s.to_member_id, s.amount]),
  [
    [mom.id, aliceM.id, "2500"],
    [mom.id, bobM.id, "2000"],
  ]
);
step("shares split, percent validation, balances, simplified settlements");

// ----- settle up and edit --------------------------------------------------------
const payment = await call(A, "POST", `/v1/groups/${trip.id}/payments`, {
  from_member_id: mom.id,
  to_member_id: aliceM.id,
  amount: "2500",
});
assert.equal(payment.kind, "payment");
group = await call(A, "GET", `/v1/groups/${trip.id}`);
assert.deepEqual(bal(aliceM.id), []);
assert.equal(group.settlements.length, 1);

const edited = await call(A, "PATCH", `/v1/expenses/${ramen.id}`, { amount: "10000" });
assert.deepEqual(
  edited.split.lines.map((l) => l.amount),
  ["5000", "5000"]
);
assert.equal(edited.updated_by.via, "app");
await call(A, "PATCH", `/v1/groups/${trip.id}`, { simplify_debts: false });
group = await call(A, "GET", `/v1/groups/${trip.id}`);
assert.ok(group.settlements.every((s) => s.from_member_id !== s.to_member_id));
await call(A, "PATCH", `/v1/groups/${trip.id}`, { simplify_debts: true });
const list = await call(A, "GET", `/v1/groups/${trip.id}/expenses?limit=2`);
assert.equal(list.expenses.length, 2);
assert.ok(list.next);
const rest = await call(A, "GET", `/v1/groups/${trip.id}/expenses?limit=2&before=${list.next}`);
assert.equal(rest.expenses.length, 1);
assert.equal((await call(A, "GET", `/v1/groups/${trip.id}/expenses?q=tax`)).expenses.length, 1);
await rejects(call(B, "POST", `/v1/groups/${trip.id}/leave`), 409, "unsettled");
await call(B, "DELETE", `/v1/expenses/${taxi.id}`);
await rejects(call(A, "GET", `/v1/expenses/${taxi.id}`), 404);
await rejects(call(A, "DELETE", `/v1/groups/${trip.id}/members/${mom.id}`), 409, "member_in_use");
step("payment, edit keeps split, pairwise mode, paging, search, delete, guards");

// ----- personal bookkeeping and stats -----------------------------------------------
const lunch = await call(A, "POST", `/v1/groups/${alice.user.personal_group_id}/expenses`, {
  description: "Lunch",
  amount: "150",
  category: "food",
});
assert.equal(lunch.currency, "TWD");
// Alice's 5000 JPY share of the ramen counts too, at the day's market rate.
const jpyToTwd = (await call(A, "GET", `/v1/rates?from=JPY&to=TWD&date=${ramen.date}`)).rate;
const twdToJpy = (await call(A, "GET", `/v1/rates?from=TWD&to=JPY&date=${lunch.date}`)).rate;
const stats = await call(A, "GET", "/v1/stats/spending?from=2000-01-01&to=2100-01-01&currency=TWD");
assert.equal(stats.total, String(150 + Math.round(5000 * Number(jpyToTwd))));
assert.equal(stats.by_category.length, 1);
const jpy = await call(A, "GET", "/v1/stats/spending?from=2000-01-01&to=2100-01-01&currency=JPY");
assert.equal(jpy.total, String(5000 + Math.round(150 * Number(twdToJpy))));
step("personal ledger, spending stats converted into one currency");

// ----- one currency per group ----------------------------------------------------------
const souvenirs = await call(A, "POST", `/v1/groups/${trip.id}/expenses`, {
  description: "Souvenirs",
  amount: "1000",
  currency: "TWD",
  rate: "4.5",
  split: { method: "equal", lines: [{ member_id: aliceM.id }, { member_id: mom.id }] },
});
assert.deepEqual(
  [souvenirs.rate, souvenirs.custom_rate, souvenirs.group_currency, souvenirs.group_amount],
  ["4.5", true, "JPY", "4500"]
);
assert.equal(souvenirs.my_share, "500");
group = await call(A, "GET", `/v1/groups/${trip.id}`);
assert.deepEqual(bal(aliceM.id), [{ currency: "JPY", amount: "4750" }]);
assert.deepEqual(bal(mom.id), [{ currency: "JPY", amount: "-4750" }]);
assert.deepEqual(
  group.settlements.map((s) => [s.from_member_id, s.to_member_id, s.currency, s.amount]),
  [[mom.id, aliceM.id, "JPY", "4750"]]
);
const market = await call(A, "PATCH", `/v1/expenses/${souvenirs.id}`, { rate: null });
assert.equal(market.custom_rate, false);
assert.equal(market.rate, twdToJpy);
assert.equal(market.group_amount, String(Math.round(1000 * Number(twdToJpy))));
assert.equal((await call(A, "PATCH", `/v1/expenses/${souvenirs.id}`, { description: "Gifts" })).custom_rate, false);
assert.equal((await call(A, "PATCH", `/v1/expenses/${souvenirs.id}`, { rate: "4.5" })).group_amount, "4500");
await rejects(call(A, "PATCH", `/v1/expenses/${souvenirs.id}`, { rate: "-1" }), 400, "invalid_rate");

// Switching the group to TWD converts everything at each expense's own date.
group = await call(A, "PATCH", `/v1/groups/${trip.id}`, { default_currency: "TWD" });
assert.ok(group.balances.flatMap((b) => b.balance).every((m) => m.currency === "TWD"));
assert.equal(
  group.balances.flatMap((b) => b.balance).reduce((sum, m) => sum + Number(m.amount), 0),
  0
);
assert.ok(group.settlements.every((s) => s.currency === "TWD"));
const ramenTwd = await call(A, "GET", `/v1/expenses/${ramen.id}`);
assert.deepEqual([ramenTwd.rate, ramenTwd.group_amount], [jpyToTwd, String(Math.round(10000 * Number(jpyToTwd)))]);
const souvenirsTwd = await call(A, "GET", `/v1/expenses/${souvenirs.id}`);
assert.deepEqual([souvenirsTwd.rate, souvenirsTwd.custom_rate, souvenirsTwd.group_amount], [null, false, "1000"]);
await call(A, "PATCH", `/v1/groups/${trip.id}`, { default_currency: "JPY" });
const ramenBack = await call(A, "GET", `/v1/expenses/${ramen.id}`);
assert.deepEqual([ramenBack.rate, ramenBack.group_amount], [null, "10000"]);
await call(A, "PATCH", `/v1/expenses/${souvenirs.id}`, { rate: "4.5" });

// The personal ledger follows the person's currency.
await call(A, "PATCH", "/v1/me", { default_currency: "USD" });
const lunchUsd = await call(A, "GET", `/v1/expenses/${lunch.id}`);
assert.equal(lunchUsd.group_currency, "USD");
assert.ok(Number(lunchUsd.group_amount) > 0 && lunchUsd.rate !== null);
await call(A, "PATCH", "/v1/me", { default_currency: "TWD" });
assert.equal((await call(A, "GET", `/v1/expenses/${lunch.id}`)).group_amount, "150");
step("one currency per group: entered and market rates, switching currency, personal ledger");

// ----- agent with a personal access token ----------------------------------------------
const pat = await call(A, "POST", "/v1/agents/tokens", { label: "Claude Code" });
assert.match(pat.token, /^even_pat_/);
const init = await mcp(pat.token, "initialize", {
  protocolVersion: "2025-06-18",
  capabilities: {},
  clientInfo: { name: "smoke", version: "1" },
});
assert.equal(init.serverInfo.name, "even");
const tools = (await mcp(pat.token, "tools/list", {})).tools.map((t) => t.name);
for (const name of ["whoami", "add_expense", "record_payment", "get_balances", "spending_summary"]) assert.ok(tools.includes(name), name);
const who = await tool(pat.token, "whoami");
assert.equal(who.user.name, `Alice ${run}`);
const added = await tool(pat.token, "add_expense", {
  group: "japan",
  description: "Onsen",
  amount: 6000,
  category: "travel",
  paid_by: "me",
  split: { method: "equal", among: ["me", "mom"] },
});
assert.equal(added.expense.added_by, `Claude Code for Alice ${run}`);
assert.deepEqual(
  added.expense.split.lines.map((l) => l.amount),
  ["3000", "3000"]
);
// Writes answer with the balances after them, the same get_group reads now.
const afterOnsen = await tool(pat.token, "get_group", { group: "japan" });
assert.deepEqual(added.group.balances, afterOnsen.balances);
assert.deepEqual(added.group.settle_up, afterOnsen.settle_up);
const snack = await tool(pat.token, "add_expense", {
  group: "japan",
  description: "Snack",
  amount: "100",
  currency: "TWD",
  rate: "4.6",
  split: { method: "equal", among: ["me"] },
});
assert.deepEqual(
  [snack.expense.rate, snack.expense.rate_source, snack.expense.in_group_currency],
  ["4.6", "entered", { amount: "460", currency: "JPY" }]
);
const onsen = await tool(pat.token, "update_expense", { expense_id: added.expense.id, amount: 8000 });
assert.deepEqual(onsen.expense.split.lines.map((l) => l.amount), ["4000", "4000"]);
assert.deepEqual(onsen.group.balances, (await tool(pat.token, "get_group", { group: "japan" })).balances);
const gone = await tool(pat.token, "delete_expense", { expense_id: onsen.expense.id });
assert.equal(gone.deleted, onsen.expense.id);
assert.notDeepEqual(gone.group.balances, onsen.group.balances);
assert.deepEqual(gone.group.balances, (await tool(pat.token, "get_group", { group: "japan" })).balances);
const coffee = await tool(pat.token, "add_expense", { description: "Coffee", amount: "120", category: "food" });
assert.equal(coffee.group.name, "personal");
const balances = await tool(pat.token, "get_balances");
assert.ok(balances.groups.some((g) => g.group === "Japan trip"));
const ambiguous = await mcp(pat.token, "tools/call", { name: "get_group", arguments: { group: "nowhere" } });
assert.ok(ambiguous.isError);
const activity = await call(A, "GET", "/v1/activity?limit=5", undefined, { "Accept-Language": "zh-Hant" });
const agentRow = activity.activity.find((a) => a.actor.via === "agent");
assert.equal(agentRow.actor.agent_name, "Claude Code");
assert.match(agentRow.summary, /Claude Code（代 Alice/);
step("PAT agent over MCP: tools, names, defaults, attribution in activity");

// ----- agent through OAuth, approved in the app ------------------------------------------
const redirectUri = "http://localhost:9876/callback";
const client = await call(null, "POST", "/oauth/register", {
  client_name: "Smoke Agent",
  redirect_uris: [redirectUri],
  token_endpoint_auth_method: "none",
  grant_types: ["authorization_code", "refresh_token"],
  response_types: ["code"],
});
const verifier = randomBytes(32).toString("base64url");
const challenge = createHash("sha256").update(verifier).digest("base64url");
const authUrl = new URL(`${BASE}/authorize`);
for (const [k, v] of Object.entries({
  response_type: "code",
  client_id: client.client_id,
  redirect_uri: redirectUri,
  code_challenge: challenge,
  code_challenge_method: "S256",
  scope: "even",
  state: "xyz",
  resource: `${BASE}/mcp`,
})) {
  authUrl.searchParams.set(k, v);
}
const authPage = await fetch(authUrl, { redirect: "manual" });
const html = await authPage.text();
assert.equal(authPage.status, 200, html);
const cookies = authPage.headers.getSetCookie().map((c) => c.split(";")[0]).join("; ");
const handle = /name="handle" value="([^"]+)"/.exec(html)[1].replace(/&amp;/g, "&");
const connectionId = /name="connection" value="([^"]+)"/.exec(html)[1];
const code = /<div class="code">([A-Z0-9-]+)<\/div>/.exec(html)[1];
assert.match(html, /Smoke Agent/);
const pending = await call(A, "GET", `/v1/agent-connect/${code.toLowerCase()}`);
assert.equal(pending.id, connectionId);
assert.equal(pending.client_name, "Smoke Agent");
assert.equal(pending.redirect_is_loopback, true);
await rejects(call(pat.token, "POST", `/v1/agent-connect/${connectionId}/approve`), 403, "app_only");
await call(A, "POST", `/v1/agent-connect/${connectionId}/approve`);
assert.equal((await fetch(`${BASE}/connect/${connectionId}/status`).then((r) => r.json())).status, "approved");
const form = new URLSearchParams({ handle, connection: connectionId, decision: "approve" });
const done = await fetch(`${BASE}/authorize`, {
  method: "POST",
  redirect: "manual",
  headers: { Cookie: cookies, "Content-Type": "application/x-www-form-urlencoded" },
  body: form,
});
assert.equal(done.status, 302, await done.text());
const location = new URL(done.headers.get("location"));
assert.equal(location.origin + location.pathname, redirectUri);
assert.equal(location.searchParams.get("state"), "xyz");
const tokenRes = await fetch(`${BASE}/oauth/token`, {
  method: "POST",
  headers: { "Content-Type": "application/x-www-form-urlencoded" },
  body: new URLSearchParams({
    grant_type: "authorization_code",
    code: location.searchParams.get("code"),
    redirect_uri: redirectUri,
    client_id: client.client_id,
    code_verifier: verifier,
    resource: `${BASE}/mcp`,
  }),
}).then((r) => r.json());
assert.ok(tokenRes.access_token, JSON.stringify(tokenRes));
const oauthWho = await tool(tokenRes.access_token, "whoami");
assert.equal(oauthWho.user.name, `Alice ${run}`);
const agents = await call(A, "GET", "/v1/agents");
const grant = agents.grants.find((g) => g.client_name === "Smoke Agent");
assert.ok(grant);
assert.ok(agents.tokens.some((t) => t.label === "Claude Code"));
await call(A, "DELETE", `/v1/agents/grants/${grant.id}`);
const revoked = await fetch(`${BASE}/mcp`, {
  method: "POST",
  headers: { Authorization: `Bearer ${tokenRes.access_token}`, "Content-Type": "application/json", Accept: "application/json, text/event-stream" },
  body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }),
});
assert.equal(revoked.status, 401);
await call(A, "DELETE", `/v1/agents/tokens/${pat.id}`);
const revokedPat = await fetch(`${BASE}/mcp`, {
  method: "POST",
  headers: { Authorization: `Bearer ${pat.token}`, "Content-Type": "application/json", Accept: "application/json, text/event-stream" },
  body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }),
});
assert.equal(revokedPat.status, 401);
step("OAuth: register, authorize page, approve in app by code, token, MCP as the user, revoke");

// ----- account deletion keeps shared history -------------------------------------------
await call(B, "DELETE", "/v1/me");
await rejects(call(B, "GET", "/v1/me"), 401);
group = await call(A, "GET", `/v1/groups/${trip.id}`);
const formerBob = group.members.find((m) => m.id === bobM.id);
assert.equal(formerBob.user_id, null);
assert.equal(formerBob.name, `Bob ${run}`);
step("account deletion turns the person into a placeholder");

const aasa = await fetch(`${BASE}/.well-known/apple-app-site-association`).then((r) => r.json());
assert.deepEqual(aasa.applinks.details[0].appIDs, ["YOUR_TEAM_ID.com.example.even"]);
step("apple-app-site-association");

console.log("\nAll smoke checks passed.");
