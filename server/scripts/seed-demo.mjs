#!/usr/bin/env node
/**
 * Fill a dev server (DEV_LOGIN=1) with a realistic family ledger for screenshots:
 *   node scripts/seed-demo.mjs [base-url] [name]
 * Then use Dev sign-in in the app with the same name (default "Alice").
 */
const BASE = process.argv[2] ?? "http://localhost:8787";
const NAME = process.argv[3] ?? "Alice";

async function call(token, method, path, body) {
  const res = await fetch(`${BASE}${path}`, {
    method,
    headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), "Content-Type": "application/json" },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`${method} ${path} → ${res.status} ${text}`);
  return text ? JSON.parse(text) : null;
}

const day = (offset) => {
  const d = new Date(Date.now() - offset * 86_400_000);
  return new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Taipei" }).format(d);
};

const { token, user } = await call(null, "POST", "/v1/auth/dev", { name: NAME });
const existing = await call(token, "GET", "/v1/groups");
if (existing.groups.some((g) => g.name === "Japan trip")) {
  console.log(`${NAME} already has demo data.`);
  process.exit(0);
}

const trip = await call(token, "POST", "/v1/groups", { name: "Japan trip", emoji: "🗾", default_currency: "JPY", members: ["Mom", "Dad", "Bob"] });
const home = await call(token, "POST", "/v1/groups", { name: "Home", emoji: "🏠", default_currency: "TWD", members: ["Bob"] });
const m = (group, name) => group.members.find((x) => (name === "me" ? x.is_me : x.name === name)).id;

const add = (group, body) => call(token, "POST", `/v1/groups/${group.id}/expenses`, body);
await add(trip, { description: "Pocket WiFi", amount: "3200", category: "travel", date: day(3), paid_by: [{ member_id: m(trip, "Mom") }] });
await add(trip, { description: "Shinkansen tickets", amount: "52000", category: "transport", date: day(1), paid_by: [{ member_id: m(trip, "Mom") }] });
await add(trip, { description: "Ichiran Ramen", amount: "16800", category: "food", date: day(0) });
await add(trip, { description: "Onsen", amount: "12000", category: "travel", date: day(0), paid_by: [{ member_id: m(trip, "Dad") }] });
await call(token, "POST", `/v1/groups/${trip.id}/payments`, { from_member_id: m(trip, "Dad"), to_member_id: m(trip, "me"), amount: "4000", date: day(2) });

await add(home, { description: "房租", amount: "18000", category: "housing", date: day(5) });
await add(home, { description: "全聯", amount: "1260", category: "groceries", date: day(2), paid_by: [{ member_id: m(home, "Bob") }] });
await add(home, { description: "電費", amount: "1480", category: "utilities", date: day(4), paid_by: [{ member_id: m(home, "Bob") }] });

const personal = { id: user.personal_group_id };
await add(personal, { description: "午餐", amount: "180", category: "food", date: day(0) });
await add(personal, { description: "咖啡", amount: "120", category: "food", date: day(1) });
await add(personal, { description: "捷運", amount: "60", category: "transport", date: day(1) });
await add(personal, { description: "Uniqlo", amount: "990", category: "shopping", date: day(3) });
await add(personal, { description: "Netflix", amount: "390", category: "entertainment", date: day(6) });

const pat = await call(token, "POST", "/v1/agents/tokens", { label: "Claude" });
await call(pat.token, "POST", `/v1/groups/${home.id}/expenses`, { description: "Costco", amount: "3450", category: "groceries", date: day(0) });

console.log(`Seeded demo data for ${NAME}. Use Dev sign-in with "${NAME}".`);
