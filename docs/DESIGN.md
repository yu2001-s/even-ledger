# Even — design

Even is a bookkeeping and bill-splitting app (记账 + 分账) for a small circle of
family and friends, distributed through TestFlight. Every action a person can
take in the iOS app is also available to their AI agent through an MCP
connector, and the app shows what an agent did on whose behalf.

## Pieces

| Piece | Where | What |
| --- | --- | --- |
| iOS app | `ios/` | SwiftUI, iOS 26+, iPhone. Sign in with Apple. XcodeGen project. |
| API Worker | `server/` | One Cloudflare Worker: REST API for the app (`/v1/*`), MCP connector (`/mcp`), OAuth 2.1 server for agents, small web pages (join links, agent approval). |
| Data | Cloudflare D1 | All ledger data (SQLite). Migrations in `server/migrations/`. |
| OAuth state | Cloudflare KV `OAUTH_KV` | Grants and tokens of `@cloudflare/workers-oauth-provider`, pending agent connections. |

Public origin (`PUBLIC_URL`): `https://even.example.workers.dev`.
It is configured once on each side (`server/wrangler.jsonc` and
`ios/Config/Shared.xcconfig`) so a custom domain is a two-line change plus a
new build (the app's associated domain must match).

## Concepts

- **User**: a person signed in with Apple. Has a display name and a default currency (`TWD` unless changed).
- **Group**: a shared ledger (`kind: "shared"`) or the user's own ledger (`kind: "personal"`, exactly one per user, created at sign-up, only the owner is a member). Personal expenses (记账) are expenses in the personal group. Each group has one currency, `default_currency` (the app calls it the primary currency): new expenses default to it, and balances and settle-up are in it. The personal group's currency is its owner's default currency.
- **Member**: a person inside one group. A member either belongs to a user (`user_id`) or is a *placeholder* (just a name, e.g. Grandma). Expenses refer to members, never users. An invite link can let someone claim a placeholder, so their history carries over.
- **Expense**: `kind: "expense"` (something bought) or `kind: "payment"` (one member paying another back, i.e. settling up). Has one or more payers and one or more split lines. Amounts per expense are in one currency; an expense in another currency than its group's also has a rate and its amounts in the group's currency (see Exchange rates).
- **Balance**: per group, per member, in the group's currency: `paid − owed`, counting each expense's group-currency amounts. Positive = is owed money.
- **Settlement suggestions**: per group, in the group's currency, a short list of transfers that zeroes all balances (greedy largest-debtor → largest-creditor).
- **Actor**: every write records who did it (`user_id`) and how (`via`: `app` or `agent`, with `agent_name` such as "Claude"). The app shows agent writes with a sparkle badge: "Claude for Alice".

## Money

Amounts travel as **decimal strings** (`"1280"`, `"12.50"`), never floats. The
server stores integer minor units using this exponent table; currencies not in
the table use 2.

| Exponent 0 | TWD JPY KRW VND IDR CLP ISK HUF |
| --- | --- |
| Exponent 2 | everything else (USD EUR CNY HKD GBP SGD MYR THB AUD CAD …) |

The server normalizes amounts to the exponent (`"12.5"` USD → `"12.50"`;
`"100.4"` TWD is rejected with 400 `invalid_amount`).

Equal and proportional splits are computed in minor units; leftover units go
one each to the split lines in the order given, so totals always match exactly.

### Split methods

`split.method` and how `split.lines[].value` is read:

| method | value | example (1000 TWD, A/B/C) |
| --- | --- | --- |
| `equal` | ignored | 334 / 333 / 333 |
| `exact` | decimal amount; must sum to the total | 500 / 300 / 200 |
| `percent` | decimal percent; must sum to 100 | 50 / 25 / 25 → 500 / 250 / 250 |
| `shares` | positive decimal weight | 2 / 1 / 1 → 500 / 250 / 250 |

Payers: `paid_by` is a list of `{member_id, amount}`; amounts must sum to the
total. A single payer may omit `amount`.

### Exchange rates

An expense (or payment) in another currency than its group's is converted when
it is saved, and the rate stays with it, so balances don't move with the
market afterwards. `rate` is how many units of the group's currency one unit
of the expense's currency was worth, as a decimal string:

- By default it is the market rate of the expense's `date`: daily tables from
  [fawazahmed0/exchange-api](https://github.com/fawazahmed0/exchange-api)
  (it has TWD, which ECB-based sources lack), crossed through USD, rounded to 8
  significant digits and cached per day in D1 (`fx_rates`). Days without a
  table yet (today before it's published, the future) use the latest one.
- Anyone can type a rate instead (their card's, say): `custom_rate: true`. It
  is kept when the expense is edited until it's cleared with `rate: null` or
  the currency changes.

The total is converted (rounding half up) and then shared out over payers and
split lines in proportion to their amounts, with leftovers in line order, so
both sides of every expense still add up to the same group-currency total and
balances always sum to zero.

Changing a group's currency converts every expense again at the market rate
of its own date; a typed rate is carried over at that date's rate between the
old and new group currency. Expenses from before groups had one currency are
converted the first time the group is read.

Spending stats are reported in one currency (the caller's default unless
given): an expense in that currency counts as recorded, any other counts in
its group's currency, converted at the market rate of its date if the group's
currency differs.

## REST API (`/v1`)

All requests and responses are JSON. Authenticated requests send
`Authorization: Bearer <token>`. Errors are `{"error": {"code": "...",
"message": "..."}}` with a 4xx/5xx status. IDs are opaque strings. Timestamps
are ISO 8601 strings in UTC (`2026-10-22T08:15:00.000Z`); expense dates are
calendar dates (`2026-10-22`).

### Objects

```jsonc
// User
{ "id": "usr_…", "name": "Alice", "email": "x@privaterelay.appleid.com" | null,
  "default_currency": "TWD", "personal_group_id": "grp_…", "created_at": "…" }

// Member
{ "id": "mem_…", "group_id": "grp_…", "name": "Mom", "user_id": "usr_…" | null,
  "is_me": true | false }

// Money
{ "currency": "TWD", "amount": "-350" }

// GroupSummary (list)
{ "id": "grp_…", "name": "Japan trip", "emoji": "🗾", "kind": "shared" | "personal",
  "default_currency": "JPY", "simplify_debts": true,
  "my_member_id": "mem_…", "my_balance": [Money],   // empty when settled, else one amount in default_currency
  "member_count": 4, "updated_at": "…" }

// Group (detail) = GroupSummary + {
  "members": [Member],
  "balances": [ { "member_id": "mem_…", "balance": [Money] } ],
  "settlements": [ { "from_member_id": "mem_…", "to_member_id": "mem_…", "currency": "JPY", "amount": "5000" } ],
  "created_at": "…" }

// Actor
{ "user_id": "usr_…", "user_name": "Alice", "via": "app" | "agent", "agent_name": "Claude" | null }

// Expense
{ "id": "exp_…", "group_id": "grp_…", "kind": "expense" | "payment",
  "description": "Ramen", "category": "food", "currency": "JPY", "amount": "4200",
  "rate": "0.2063" | null,        // group-currency units per unit of `currency`; null when they're the same
  "custom_rate": false,           // the rate was typed in rather than the market rate of `date`
  "group_currency": "TWD", "group_amount": "866",
  "date": "2026-10-20", "note": "" ,
  "paid_by": [ { "member_id": "mem_…", "amount": "4200" } ],
  "split": { "method": "equal", "lines": [ { "member_id": "mem_…", "value": null, "amount": "1400" } ] },
  "my_share": "1400" | null,      // what the caller's member owes on this expense
  "my_net": "-1400" | null,       // paid − owed for the caller's member
  "created_by": Actor, "updated_by": Actor | null,
  "created_at": "…", "updated_at": "…" }

// Activity
{ "id": "act_…", "group_id": "grp_…", "group_name": "Japan trip",
  "action": "expense.created" | "expense.updated" | "expense.deleted" | "payment.created" | "group.created" | "group.updated" | "member.added" | "member.joined" | "member.removed",
  "summary": "Alice added “Ramen” (¥4,200)", "actor": Actor,
  "expense_id": "exp_…" | null, "created_at": "…" }
```

Categories (string keys; the app maps each to a symbol and a localized name):
`food, groceries, transport, housing, utilities, entertainment, shopping,
travel, health, gifts, education, pets, general`. Payments use `payment`.

### Endpoints

| Method & path | Body / query | Returns |
| --- | --- | --- |
| `POST /v1/auth/apple` | `{identity_token, name?}` (name only on first Apple sign-in) | `{token, user}` |
| `POST /v1/auth/dev` | `{name}` — only when the Worker has `DEV_LOGIN=1` (local dev) | `{token, user}` |
| `POST /v1/auth/signout` | — | `204` (revokes this token) |
| `GET /v1/me` | — | `User` |
| `PATCH /v1/me` | `{name?, default_currency?}` | `User` |
| `DELETE /v1/me` | — | `204`. Deletes the account: the user's members become placeholders with the same name, personal ledger is deleted, tokens and agent grants revoked. |
| `GET /v1/groups` | — | `{groups: [GroupSummary]}` shared groups by `updated_at` desc, personal group first |
| `POST /v1/groups` | `{name, emoji?, default_currency?, members?: [name]}` | `Group` (caller is added as a member) |
| `GET /v1/groups/:id` | — | `Group` |
| `PATCH /v1/groups/:id` | `{name?, emoji?, default_currency?, simplify_debts?}` (a new currency converts every expense again) | `Group` |
| `DELETE /v1/groups/:id` | — | `204` (shared groups only; archives it for everyone) |
| `POST /v1/groups/:id/members` | `{name}` | `Member` (placeholder) |
| `PATCH /v1/groups/:id/members/:mid` | `{name}` | `Member` |
| `DELETE /v1/groups/:id/members/:mid` | — | `204`; `409 member_in_use` if they appear in any expense |
| `POST /v1/groups/:id/leave` | — | `204`; `409 unsettled` unless the caller's balance is zero |
| `POST /v1/groups/:id/invites` | `{member_id?}` | `{code, url, expires_at}` — `url` is `PUBLIC_URL/join/<code>` |
| `GET /v1/invites/:code` | — | `{group: {id, name, emoji, member_count}, claimable: [Member], already_member: bool}` |
| `POST /v1/invites/:code/accept` | `{member_id?}` (claim a placeholder) | `Group` |
| `GET /v1/groups/:id/expenses` | `?limit=50&before=<cursor>&q=&category=&from=YYYY-MM-DD&to=YYYY-MM-DD` | `{expenses: [Expense], next: cursor | null}` newest first (by date, then created_at) |
| `POST /v1/groups/:id/expenses` | `{description, amount, currency?, rate?, category?, date?, note?, paid_by?, split?}` defaults: group currency, market rate, `general`, today (Asia/Taipei), caller pays all, equal split among all current members | `Expense` |
| `GET /v1/expenses/:id` | — | `Expense` |
| `PATCH /v1/expenses/:id` | any field of the create body; `paid_by`/`split` replace wholesale; `rate: null` goes back to the market rate | `Expense` |
| `DELETE /v1/expenses/:id` | — | `204` |
| `POST /v1/groups/:id/payments` | `{from_member_id, to_member_id, amount, currency?, rate?, date?, note?}` | `Expense` (`kind: "payment"`) |
| `GET /v1/rates` | `?from=CNY&to=TWD&date=YYYY-MM-DD` (date defaults to today) | `{from, to, date, rate}` — the market rate an expense would get, for previews |
| `GET /v1/activity` | `?limit=50&before=<cursor>&group_id=` | `{activity: [Activity], next}` |
| `GET /v1/stats/spending` | `?from=YYYY-MM-DD&to=YYYY-MM-DD&currency=TWD&group_id=&scope=me\|group` (`group` = everything spent in the group; needs `group_id`) | `{currency, total, count, by_category: [{category, amount}], by_month: [{month: "2026-10", amount}], by_day: [{date: "2026-10-22", amount}]}` — the caller's own share of expenses (payments excluded), every currency converted into `currency` |
| `GET /v1/agents` | — | `{grants: [{id, client_name, created_at, scope}], tokens: [{id, label, created_at, last_used_at}]}` |
| `POST /v1/agents/tokens` | `{label}` | `{id, label, token, created_at}` — token shown once (`even_pat_…`) |
| `DELETE /v1/agents/tokens/:id` | — | `204` |
| `DELETE /v1/agents/grants/:id` | — | `204` |
| `GET /v1/agent-connect/:ref` | `ref` = connect id from the link, or the 8-character code the web page shows | `{id, client_name, client_domain, redirect_host, status: "pending"|"approved"|"denied", expires_at}` |
| `POST /v1/agent-connect/:id/approve` | — | `204` |
| `POST /v1/agent-connect/:id/deny` | — | `204` |

## Agent connector (`/mcp`)

Streamable HTTP, stateless, protected by OAuth 2.1 (dynamic client
registration and client ID metadata documents). Personal access tokens
(`even_pat_…`, created in the app) also work as bearer tokens for agents that
cannot do OAuth, on both `/mcp` and `/v1`.

**Approving an agent** (device-style, no password on the web):

1. The agent (Claude, ChatGPT, Claude Code…) opens `/authorize`.
2. The page shows a QR code, an "Open in Even" button and an 8-character code (e.g. `K7QM-3XPD`), then waits.
3. On the phone, the link `PUBLIC_URL/connect/<id>` opens the app (universal link), or the user types the code under Settings → Agents → Connect an agent. The app shows the agent's name and where access goes, and the user approves.
4. The waiting page notices, finishes OAuth and returns to the agent. The grant belongs to that user.

Tools (member references accept an ID, a member name, or `"me"`; amounts are
decimal strings or numbers):

`whoami`, `list_groups`, `get_group`, `create_group`, `update_group`,
`add_member`, `create_invite_link`, `list_expenses`, `get_expense`,
`add_expense`, `update_expense`, `delete_expense`, `record_payment`,
`get_balances`, `spending_summary`, `recent_activity`.

Personal bookkeeping goes through the same tools with the personal group
(`group: "personal"`).

## iOS app

- iOS 26.0+, iPhone, SwiftUI, Swift 6 strict concurrency, `@Observable` stores, no third-party packages.
- Look: always dark. Near-black background, graphite cards, white type, one amber accent (#F9BA2B) for the add button, chart bars and selection; green for money owed to you, coral for money you owe. Categories are emoji on graphite circles. Tokens live in `ios/Even/Core/Theme.swift`.
- Languages: English, 繁體中文, 简体中文 (String Catalog).
- Navigation: a floating glass tab bar with four icon-only tabs — **Overview** (this month's spending with a 7-day chart, balances with who-pays-whom, groups), **Activity** (feed with agent badges), **Stats** (tiles, category donut, 12-month bars), **Settings** (profile, currency, agents, account) — and a separate amber **+** that adds to the group on screen, else the last group used, else the personal ledger.
- Adding an expense: + → amount → description → Save. The category is guessed from the description; payer, split and date are chips that only need touching when the defaults are wrong.
- Universal links: `/join/<code>` (join a group) and `/connect/<id>` (approve an agent). Associated domain `applinks:<PUBLIC_HOST>`.
- Session token in the Keychain. Last-known data cached on disk so launch is instant and offline reads work.
- Bundle ID `com.example.even`, team `YOUR_TEAM_ID`, TestFlight only.
