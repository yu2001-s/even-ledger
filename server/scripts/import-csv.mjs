#!/usr/bin/env node
/**
 * Turn a two-person export from the previous split app into SQL for one Even
 * group. Columns: Name, Category, Date, Currency, Exchange Rate, Amount,
 * "<A> (Owed)", "<B> (Owed)", "<A> (Lent)", "<B> (Lent)" ("Lent" is what each
 * paid, "Owed" each person's share).
 *
 *   node scripts/import-csv.mjs <export.csv> --group grp_… --actor usr_… \
 *     --member "Alice=mem_…" --member "Bob=mem_…" --source "Home" > import.sql
 *
 * Everything is converted to the group's currency (TWD) with each row's own
 * exchange rate; the original amount goes in the note. TWD has no decimals,
 * so half-unit shares are rounded towards whichever person the running
 * rounding has favored less, keeping the final balance within one dollar of
 * the source. Transfers become payments. Income a person kept is skipped;
 * income shared between both becomes the payment that settles their part.
 * Writes one "imported N entries" activity row instead of one per entry.
 */
import { readFileSync } from "node:fs";
import { randomBytes } from "node:crypto";

const args = process.argv.slice(2);
const flag = (name) => {
  const values = [];
  args.forEach((a, i) => a === `--${name}` && values.push(args[i + 1]));
  return values;
};
const [file] = args;
const groupId = flag("group")[0];
const actorId = flag("actor")[0];
const source = flag("source")[0] ?? "import";
const members = Object.fromEntries(flag("member").map((m) => m.split("=")));
if (!file || !groupId || !actorId || Object.keys(members).length !== 2) {
  console.error("usage: import-csv.mjs <csv> --group <id> --actor <user id> --member 'Name=mem_…' --member 'Name=mem_…' [--source name]");
  process.exit(2);
}

const CATEGORY = {
  "Dining out": "food",
  Grocery: "groceries",
  Transportation: "transport",
  Shopping: "shopping",
  Household: "housing",
  Bill: "utilities",
  Entertainment: "entertainment",
  Other: "general",
};
const SYMBOL = { TWD: "NT$", JPY: "¥", CNY: "CN¥", USD: "$" };
const MONTHS = { Jan: "01", Feb: "02", Mar: "03", Apr: "04", May: "05", Jun: "06", Jul: "07", Aug: "08", Sep: "09", Oct: "10", Nov: "11", Dec: "12" };

function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = "";
  let quoted = false;
  for (let i = 0; i < text.length; i += 1) {
    const c = text[i];
    if (quoted) {
      if (c === '"' && text[i + 1] === '"') { field += '"'; i += 1; }
      else if (c === '"') quoted = false;
      else field += c;
    } else if (c === '"') quoted = true;
    else if (c === ",") { row.push(field); field = ""; }
    else if (c === "\n" || c === "\r") {
      if (c === "\r" && text[i + 1] === "\n") i += 1;
      row.push(field); rows.push(row); row = []; field = "";
    } else field += c;
  }
  if (field || row.length) { row.push(field); rows.push(row); }
  return rows;
}

/** "1,020.50" → 102050 (hundredths), exactly. */
function cents(text) {
  const [whole, frac = ""] = text.replace(/,/g, "").split(".");
  return Number(whole) * 100 + Number((frac + "00").slice(0, 2));
}

function isoDate(text) {
  const m = /^(\w{3}) (\d{1,2}), (\d{4})$/.exec(text.trim());
  if (!m) throw new Error(`Unreadable date "${text}"`);
  return `${m[3]}-${MONTHS[m[1]]}-${m[2].padStart(2, "0")}`;
}

const ALPHABET = "0123456789abcdefghjkmnpqrstvwxyz";
const newId = (prefix) => `${prefix}_${[...randomBytes(20)].map((b) => ALPHABET[b & 31]).join("")}`;
const sql = (v) => (v === null || v === undefined ? "NULL" : typeof v === "number" ? String(v) : `'${String(v).replace(/'/g, "''")}'`);
const money = (minor, currency) => `${SYMBOL[currency] ?? `${currency} `}${(minor / 100).toLocaleString("en-US", { minimumFractionDigits: minor % 100 ? 2 : 0 })}`;

const rows = parseCsv(readFileSync(file, "utf8").replace(/^﻿/, ""));
const header = rows[0];
const people = [header[6], header[7]].map((h) => h.replace(/ \(Owed\)$/, ""));
for (const p of people) if (!members[p]) throw new Error(`No --member for "${p}"`);
const memberOf = people.map((p) => members[p]);

const out = [];
const stats = { expenses: 0, payments: 0, skipped: [], converted: 0 };
// Exact net (paid − owed) in TWD hundredths, and what was imported, for person 0.
let exactNet = 0;
let importedNet = 0;
let index = 0;

/** Round two hundredths values to whole TWD with the given total, favoring the person the rounding has short-changed. */
function roundPair(values, total) {
  const floors = values.map((v) => Math.floor(v / 100));
  let left = total - floors[0] - floors[1];
  const result = [...floors];
  const order = [0, 1].sort((a, b) => (values[b] % 100) - (values[a] % 100));
  for (const i of order) if (left > 0 && values[i] % 100) { result[i] += 1; left -= 1; }
  for (const i of [0, 1]) if (left > 0) { result[i] += 1; left -= 1; }
  return result;
}

for (const r of rows.slice(1)) {
  if (r.length !== header.length) continue; // footer ("Exported at …")
  const [name, category, dateText, currency, rateText, amountText] = r;
  const date = isoDate(dateText);
  const rate = currency === "TWD" ? 1 : Number(rateText);
  const conv = (v) => (currency === "TWD" ? v : Math.round(v * rate));
  const owed = [cents(r[6]), cents(r[7])].map(conv);
  const paid = [cents(r[8]), cents(r[9])].map(conv);
  const totalExact = cents(amountText);
  const total = Math.round((currency === "TWD" ? totalExact : totalExact * rate) / 100);
  const note =
    currency === "TWD" ? "" : `原始金額 ${money(totalExact, currency)}（匯率 ${rateText}）`;
  const net = [paid[0] - owed[0], paid[1] - owed[1]];

  const id = newId("exp");
  const createdAt = new Date(Date.parse(`${date}T04:00:00Z`) + index * 1000).toISOString();
  index += 1;
  const insertExpense = (kind, cat, description, method, extraNote = "") =>
    out.push(
      `INSERT INTO expenses (id, group_id, kind, description, category, currency, amount, date, note, split_method, created_by, created_via, created_agent, created_at, updated_at) VALUES (${[
        id, groupId, kind, description.slice(0, 200), cat, "TWD", total, date, [note, extraNote].filter(Boolean).join("\n"), method, actorId, "app", null, createdAt, createdAt,
      ].map(sql).join(", ")});`
    );

  if (category === "Income" || category === "Transfer") {
    // Money moving between the two: a payment from whoever comes out ahead to the other.
    if (net[0] === 0 && net[1] === 0) {
      stats.skipped.push(`${date} ${name} ${money(totalExact, currency)}`);
      continue;
    }
    const from = net[0] > 0 ? 0 : 1;
    const to = 1 - from;
    const amount = Math.round(net[from] / 100);
    if (category === "Income") {
      // The payment is for the receiver's share, not the whole income.
      const extra = `舊 App 的收入：${people[to]} 收到 ${money(totalExact, currency)}，其中 ${money(net[from], "TWD")} 屬於 ${people[from]}`;
      out.push(
        `INSERT INTO expenses (id, group_id, kind, description, category, currency, amount, date, note, split_method, created_by, created_via, created_agent, created_at, updated_at) VALUES (${[
          id, groupId, "payment", name.slice(0, 200), "payment", "TWD", amount, date, extra, "exact", actorId, "app", null, createdAt, createdAt,
        ].map(sql).join(", ")});`
      );
    } else {
      insertExpense("payment", "payment", "Payment", "exact");
    }
    const amt = category === "Income" ? amount : total;
    out.push(`INSERT INTO expense_payers (expense_id, member_id, position, amount) VALUES (${sql(id)}, ${sql(memberOf[from])}, 0, ${amt});`);
    out.push(`INSERT INTO expense_splits (expense_id, member_id, position, value, amount) VALUES (${sql(id)}, ${sql(memberOf[to])}, 0, ${sql(String(amt))}, ${amt});`);
    exactNet += net[0];
    importedNet += from === 0 ? amt * 100 : -amt * 100;
    stats.payments += 1;
    stats.converted += currency === "TWD" ? 0 : 1;
    continue;
  }

  // An expense. Payers first: whole TWD that add up to the total.
  const payerIdx = [0, 1].filter((i) => paid[i] > 0);
  const payerAmounts = payerIdx.length === 1 ? [total] : roundPair(paid, total);
  // Shares: steer half units so the running rounding stays near zero.
  const sharerIdx = [0, 1].filter((i) => owed[i] > 0);
  let shares;
  let method;
  let order = sharerIdx;
  if (sharerIdx.length === 1) {
    shares = [total];
    method = "equal";
  } else {
    const drift = importedNet - exactNet; // > 0: person 0 has been credited too much
    const floor0 = Math.floor(owed[0] / 100);
    const candidates = [floor0, floor0 + 1].filter((v) => v >= 0 && v <= total);
    const paid0 = payerIdx.length === 1 ? (payerIdx[0] === 0 ? total : 0) : payerAmounts[payerIdx.indexOf(0)];
    const score = (o0) => Math.abs(drift + (paid0 - o0) * 100 - net[0]);
    const owed0 = owed[0] % 100 ? candidates.sort((a, b) => score(a) - score(b))[0] : owed[0] / 100;
    shares = [owed0, total - owed0];
    if (owed[0] === owed[1]) {
      // Equal split: Even gives the odd unit to the first line, so put that person first.
      method = "equal";
      order = shares[0] >= shares[1] ? [0, 1] : [1, 0];
      shares = order.map((i) => shares[i]);
    } else {
      method = "exact";
    }
  }
  insertExpense("expense", CATEGORY[category] ?? "general", name, method);
  payerIdx.forEach((p, pos) =>
    out.push(`INSERT INTO expense_payers (expense_id, member_id, position, amount) VALUES (${sql(id)}, ${sql(memberOf[p])}, ${pos}, ${payerAmounts[pos]});`)
  );
  order.forEach((p, pos) =>
    out.push(
      `INSERT INTO expense_splits (expense_id, member_id, position, value, amount) VALUES (${sql(id)}, ${sql(memberOf[p])}, ${pos}, ${method === "exact" ? sql(String(shares[pos])) : "NULL"}, ${shares[pos]});`
    )
  );
  const paidBy0 = payerIdx.includes(0) ? payerAmounts[payerIdx.indexOf(0)] : 0;
  const owedBy0 = order.includes(0) ? shares[order.indexOf(0)] : 0;
  exactNet += net[0];
  importedNet += (paidBy0 - owedBy0) * 100;
  stats.expenses += 1;
  stats.converted += currency === "TWD" ? 0 : 1;
}

const count = stats.expenses + stats.payments;
const now = new Date().toISOString();
out.push(
  `INSERT INTO activity (id, group_id, action, details, actor_user_id, actor_name, via, agent_name, expense_id, created_at) VALUES (${[
    newId("act"), groupId, "group.imported", JSON.stringify({ count, source }), actorId,
  ].map(sql).join(", ")}, (SELECT name FROM users WHERE id = ${sql(actorId)}), 'app', NULL, NULL, ${sql(now)});`
);
out.push(`UPDATE groups SET updated_at = ${sql(now)} WHERE id = ${sql(groupId)};`);

process.stdout.write(out.join("\n") + "\n");
console.error(
  JSON.stringify(
    {
      expenses: stats.expenses,
      payments: stats.payments,
      converted_to_twd: stats.converted,
      skipped: stats.skipped,
      [`${people[0]} net (source, TWD)`]: (exactNet / 100).toFixed(2),
      [`${people[0]} net (imported, TWD)`]: importedNet / 100,
    },
    null,
    1
  )
);
