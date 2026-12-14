/**
 * The ledger as one person (or their agent) sees it. The REST API and the MCP
 * connector both go through this class, so every rule — who may see a group,
 * how amounts are split, what lands in the activity feed — is enforced once.
 */
import type { Actor, Env } from "../env.js";
import { renderSummary, type ActivityAction, type ActivityDetails } from "./activity.js";
import { ApiError, notFound } from "./errors.js";
import { Rates, rateString } from "./fx.js";
import {
  convert,
  fromMinor,
  normalizeCurrency,
  parseRate,
  resolvePayers,
  resolveSplit,
  toGroupCurrency,
  toMinor,
  type PayerInput,
  type SplitLineInput,
  type SplitMethod,
} from "./money.js";
import { pairwise, simplify, type LedgerEntry, type Transfer } from "./settle.js";
import { addDays, cleanText, isDate, newCode, newId, now, today } from "./util.js";

export const CATEGORIES = [
  "food",
  "groceries",
  "transport",
  "housing",
  "utilities",
  "entertainment",
  "shopping",
  "travel",
  "health",
  "gifts",
  "education",
  "pets",
  "general",
] as const;

const SPLIT_METHODS: SplitMethod[] = ["equal", "exact", "percent", "shares"];
const INVITE_DAYS = 14;
const MAX_PAGE = 200;

// ---------------------------------------------------------------------------
// Rows and views

interface UserRow {
  id: string;
  name: string;
  email: string | null;
  default_currency: string;
  personal_group_id: string | null;
  created_at: string;
}

interface GroupRow {
  id: string;
  kind: "shared" | "personal";
  name: string;
  emoji: string | null;
  default_currency: string;
  simplify_debts: number;
  created_at: string;
  updated_at: string;
  archived_at: string | null;
}

interface MemberRow {
  id: string;
  group_id: string;
  user_id: string | null;
  name: string;
  position: number;
  left_at: string | null;
}

interface ExpenseRow {
  id: string;
  group_id: string;
  kind: "expense" | "payment";
  description: string;
  category: string;
  currency: string;
  amount: number;
  date: string;
  note: string;
  split_method: SplitMethod;
  rate: string | null;
  rate_custom: number;
  group_amount: number | null;
  created_by: string | null;
  created_via: "app" | "agent";
  created_agent: string | null;
  updated_by: string | null;
  updated_via: "app" | "agent" | null;
  updated_agent: string | null;
  created_at: string;
  updated_at: string;
  created_by_name: string | null;
  updated_by_name: string | null;
}

interface LineRow {
  expense_id: string;
  member_id: string;
  position: number;
  amount: number;
  value?: string | null;
  group_amount?: number | null;
}

export interface MoneyView {
  currency: string;
  amount: string;
}

export interface UserView {
  id: string;
  name: string;
  email: string | null;
  default_currency: string;
  personal_group_id: string;
  created_at: string;
}

export interface MemberView {
  id: string;
  group_id: string;
  name: string;
  user_id: string | null;
  is_me: boolean;
  active: boolean;
}

export interface GroupSummaryView {
  id: string;
  name: string;
  emoji: string | null;
  kind: "shared" | "personal";
  default_currency: string;
  simplify_debts: boolean;
  my_member_id: string;
  my_balance: MoneyView[];
  member_count: number;
  updated_at: string;
}

export interface SettlementView {
  from_member_id: string;
  to_member_id: string;
  currency: string;
  amount: string;
}

export interface GroupView extends GroupSummaryView {
  members: MemberView[];
  balances: { member_id: string; balance: MoneyView[] }[];
  settlements: SettlementView[];
  created_at: string;
}

export interface ActorView {
  user_id: string | null;
  user_name: string;
  via: "app" | "agent";
  agent_name: string | null;
}

export interface ExpenseView {
  id: string;
  group_id: string;
  kind: "expense" | "payment";
  description: string;
  category: string;
  currency: string;
  amount: string;
  /** Units of the group's currency one unit of `currency` was worth; null when they're the same. */
  rate: string | null;
  /** The rate was typed in rather than the market rate of `date`. */
  custom_rate: boolean;
  group_currency: string;
  /** `amount` in the group's currency: what balances and settle-up count. */
  group_amount: string;
  date: string;
  note: string;
  paid_by: { member_id: string; amount: string }[];
  split: { method: SplitMethod; lines: { member_id: string; value: string | null; amount: string }[] };
  my_share: string | null;
  my_net: string | null;
  created_by: ActorView;
  updated_by: ActorView | null;
  created_at: string;
  updated_at: string;
}

export interface ActivityView {
  id: string;
  group_id: string;
  group_name: string;
  action: string;
  summary: string;
  actor: ActorView;
  expense_id: string | null;
  created_at: string;
}

export interface ExpenseInput {
  description?: unknown;
  amount?: unknown;
  currency?: unknown;
  category?: unknown;
  date?: unknown;
  note?: unknown;
  /** Group-currency units per unit of `currency`; null resets to the market rate. */
  rate?: unknown;
  paid_by?: PayerInput[];
  split?: { method?: unknown; lines?: SplitLineInput[] };
}

export interface PaymentInput {
  from_member_id: string;
  to_member_id: string;
  amount: unknown;
  currency?: unknown;
  rate?: unknown;
  date?: unknown;
  note?: unknown;
}

export interface ExpenseFilters {
  limit?: number;
  before?: string | null;
  q?: string | null;
  category?: string | null;
  from?: string | null;
  to?: string | null;
}

const FORMER_USER = "Former member";

/** A balance as the API's list of money: empty when settled, else one amount in the group's currency. */
function money(net: number | undefined, currency: string): MoneyView[] {
  return net ? [{ currency, amount: fromMinor(net, currency) }] : [];
}

/** A line's amount in the group's currency. Reads come after convertPending, so it is always set. */
function groupMinor(line: { group_amount?: number | null }): number {
  return line.group_amount ?? 0;
}

interface Resolved {
  currency: string;
  amount: number;
  date: string;
  payers: { member_id: string; amount: number }[];
  splits: { member_id: string; value: string | null; amount: number }[];
}

/** A resolved expense with its group-currency side. */
type InGroupCurrency<T extends Resolved> = Omit<T, "payers" | "splits"> & {
  rate: string | null;
  custom: boolean;
  groupAmount: number;
  payers: (Resolved["payers"][number] & { group_amount: number })[];
  splits: (Resolved["splits"][number] & { group_amount: number })[];
};

/** Rows to put into a (new) group currency. */
interface ConversionRow {
  id: string;
  currency: string;
  amount: number;
  date: string;
  rate: string | null;
  rate_custom: number;
}

function encodeCursor(parts: string[]): string {
  return btoa(JSON.stringify(parts)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function decodeCursor(cursor: string, size: number): string[] {
  try {
    const parts = JSON.parse(atob(cursor.replace(/-/g, "+").replace(/_/g, "/")));
    if (Array.isArray(parts) && parts.length === size && parts.every((p) => typeof p === "string")) return parts;
  } catch {
    // fall through
  }
  throw new ApiError(400, "invalid_cursor", "The page cursor is not valid.");
}

function pageSize(limit: number | undefined): number {
  const value = Number(limit ?? 50);
  return Number.isFinite(value) ? Math.min(Math.max(Math.trunc(value), 1), MAX_PAGE) : 50;
}

/**
 * A condition repeated in every statement of a batch, so the whole batch
 * applies or none of it does. D1 has no interactive transactions: what a write
 * read before its batch may have changed by the time the batch runs, and the
 * guard checks it again inside the batch. The statement that changes what the
 * guard reads goes last.
 */
interface Guard {
  sql: string;
  params: unknown[];
}

/** " AND <guard>" for a WHERE clause, or nothing. */
function and(guard?: Guard): string {
  return guard ? ` AND ${guard.sql}` : "";
}

/** The row of an INSERT: "VALUES (…)", or "SELECT … WHERE <guard>" to insert it only while the guard holds. */
function values(placeholders: string, guard?: Guard): string {
  return guard ? `SELECT ${placeholders} WHERE ${guard.sql}` : `VALUES (${placeholders})`;
}

/** The guard's parameters, bound after the statement's own. */
function params(guard?: Guard): unknown[] {
  return guard?.params ?? [];
}

/**
 * Holds while an expense resolved against `group` can still be written as is:
 * the group has the currency its group-currency amounts are in, and everyone
 * it names is still a member (rather than removed in the meantime).
 */
function stillValid(group: GroupRow, r: Resolved): Guard {
  const members = [...new Set([...r.payers, ...r.splits].map((line) => line.member_id))];
  return {
    sql: `EXISTS (SELECT 1 FROM groups WHERE id = ? AND default_currency = ?)
      AND (SELECT COUNT(*) FROM members WHERE group_id = ? AND id IN (SELECT value FROM json_each(?))) = ?`,
    params: [group.id, group.default_currency, group.id, JSON.stringify(members), members.length],
  };
}

/** Holds while no expense of the group has changed since it was read: every expense write bumps the group's updated_at. */
function unchanged(group: GroupRow): Guard {
  return {
    sql: "EXISTS (SELECT 1 FROM groups WHERE id = ? AND default_currency = ? AND updated_at = ?)",
    params: [group.id, group.default_currency, group.updated_at],
  };
}

const ATTEMPTS = 3;

/** Run a write until its guard holds, reading what it depends on afresh each time. `write` returns undefined when nothing was written. */
async function retry<T>(write: () => Promise<T | undefined>): Promise<T> {
  for (let attempt = 0; attempt < ATTEMPTS; attempt++) {
    const result = await write();
    if (result !== undefined) return result;
  }
  throw new ApiError(409, "conflict", "The group changed while saving. Try again.");
}

// ---------------------------------------------------------------------------

export class Ledger {
  private readonly db: D1Database;
  private readonly rates: Rates;
  private userRow: UserRow | null = null;

  constructor(
    readonly env: Env,
    readonly actor: Actor
  ) {
    this.db = env.DB;
    this.rates = new Rates(env.DB);
  }

  // ----- the caller ------------------------------------------------------

  async user(): Promise<UserRow> {
    if (!this.userRow) {
      this.userRow = await this.db
        .prepare("SELECT id, name, email, default_currency, personal_group_id, created_at FROM users WHERE id = ?")
        .bind(this.actor.userId)
        .first<UserRow>();
      if (!this.userRow) throw new ApiError(401, "unauthorized", "This account no longer exists.");
    }
    return this.userRow;
  }

  async me(): Promise<UserView> {
    const user = await this.user();
    return {
      id: user.id,
      name: user.name,
      email: user.email,
      default_currency: user.default_currency,
      personal_group_id: user.personal_group_id ?? "",
      created_at: user.created_at,
    };
  }

  async updateMe(patch: { name?: unknown; default_currency?: unknown }): Promise<UserView> {
    const user = await this.user();
    const name = patch.name === undefined ? user.name : cleanText(patch.name, "name", 60);
    const currency = patch.default_currency === undefined ? user.default_currency : normalizeCurrency(patch.default_currency);
    await retry(async () => {
      const ts = now();
      const personal = user.personal_group_id
        ? await this.db.prepare("SELECT * FROM groups WHERE id = ?").bind(user.personal_group_id).first<GroupRow>()
        : null;
      const guard = personal && currency !== personal.default_currency ? unchanged(personal) : undefined;
      const statements = [
        this.db
          .prepare(`UPDATE users SET name = ?, default_currency = ?, updated_at = ? WHERE id = ?${and(guard)}`)
          .bind(name, currency, ts, user.id, ...params(guard)),
      ];
      if (personal) {
        statements.push(
          this.db
            .prepare(`UPDATE members SET name = ? WHERE group_id = ? AND user_id = ?${and(guard)}`)
            .bind(name, personal.id, user.id, ...params(guard)),
          ...(guard ? await this.reconvert(personal, currency, guard) : []),
          this.db
            .prepare(`UPDATE groups SET default_currency = ?, updated_at = ? WHERE id = ?${and(guard)}`)
            .bind(currency, ts, personal.id, ...params(guard))
        );
      }
      const [updated] = await this.db.batch(statements);
      return updated.meta.changes ? true : undefined;
    });
    this.userRow = null;
    return this.me();
  }

  // ----- groups ----------------------------------------------------------

  /** The group and the caller's member in it; 404 when the caller is not a current member. */
  private async access(groupId: string, options: { write?: boolean } = {}): Promise<{ group: GroupRow; me: MemberRow }> {
    const group = await this.db.prepare("SELECT * FROM groups WHERE id = ?").bind(groupId).first<GroupRow>();
    const me = group
      ? await this.db
          .prepare("SELECT * FROM members WHERE group_id = ? AND user_id = ? AND left_at IS NULL")
          .bind(groupId, this.actor.userId)
          .first<MemberRow>()
      : null;
    if (!group || !me) throw notFound("Group");
    if (options.write && group.archived_at) throw new ApiError(409, "archived", "This group was deleted.");
    return { group, me };
  }

  private async members(groupId: string): Promise<MemberRow[]> {
    const { results } = await this.db
      .prepare("SELECT * FROM members WHERE group_id = ? ORDER BY position, created_at")
      .bind(groupId)
      .all<MemberRow>();
    return results;
  }

  private memberView(row: MemberRow): MemberView {
    return {
      id: row.id,
      group_id: row.group_id,
      name: row.name,
      user_id: row.user_id,
      is_me: row.user_id === this.actor.userId,
      active: row.left_at === null,
    };
  }

  /** Net balance per member in the group's currency (positive: is owed money). */
  private async balances(groupId: string): Promise<Map<string, number>> {
    const { results } = await this.db
      .prepare(
        `SELECT x.member_id AS member_id, SUM(x.amount) AS net
         FROM (
           SELECT expense_id, member_id, group_amount AS amount FROM expense_payers
           UNION ALL
           SELECT expense_id, member_id, -group_amount FROM expense_splits
         ) x JOIN expenses e ON e.id = x.expense_id
         WHERE e.group_id = ? AND e.deleted_at IS NULL
         GROUP BY x.member_id`
      )
      .bind(groupId)
      .all<{ member_id: string; net: number }>();
    return new Map(results.map((row) => [row.member_id, row.net]));
  }

  /** Every expense of the group in the group's currency. */
  private async entries(group: GroupRow): Promise<LedgerEntry[]> {
    const [expenses, payers, splits] = await this.db.batch<{ id: string } & LineRow>([
      this.db.prepare("SELECT id FROM expenses WHERE group_id = ? AND deleted_at IS NULL").bind(group.id),
      this.db
        .prepare(
          `SELECT p.expense_id, p.member_id, p.group_amount, p.position FROM expense_payers p
           JOIN expenses e ON e.id = p.expense_id WHERE e.group_id = ? AND e.deleted_at IS NULL ORDER BY p.position`
        )
        .bind(group.id),
      this.db
        .prepare(
          `SELECT s.expense_id, s.member_id, s.group_amount, s.position FROM expense_splits s
           JOIN expenses e ON e.id = s.expense_id WHERE e.group_id = ? AND e.deleted_at IS NULL ORDER BY s.position`
        )
        .bind(group.id),
    ]);
    const byId = new Map<string, LedgerEntry>();
    for (const row of expenses.results) byId.set(row.id, { currency: group.default_currency, payers: [], splits: [] });
    for (const row of payers.results) byId.get(row.expense_id)?.payers.push({ member_id: row.member_id, amount: groupMinor(row) });
    for (const row of splits.results) byId.get(row.expense_id)?.splits.push({ member_id: row.member_id, amount: groupMinor(row) });
    return [...byId.values()];
  }

  // ----- group currency --------------------------------------------------

  /**
   * Convert expenses that have no group-currency amount yet (recorded before
   * groups had one currency) at the market rate of their date. Runs before
   * anything reads balances, in one group or all of the caller's.
   */
  private async convertPending(groupId?: string): Promise<void> {
    const { results } = await this.db
      .prepare(
        `SELECT e.id, e.currency, e.amount, e.date, e.rate, e.rate_custom, g.default_currency AS group_currency
         FROM expenses e JOIN groups g ON g.id = e.group_id
         WHERE e.group_amount IS NULL AND e.deleted_at IS NULL AND ${
           groupId ? "e.group_id = ?" : "e.group_id IN (SELECT group_id FROM members WHERE user_id = ? AND left_at IS NULL)"
         }`
      )
      .bind(groupId ?? this.actor.userId)
      .all<ConversionRow & { group_currency: string }>();
    if (results.length === 0) return;
    const byCurrency = new Map<string, ConversionRow[]>();
    for (const row of results) byCurrency.set(row.group_currency, [...(byCurrency.get(row.group_currency) ?? []), row]);
    const statements: D1PreparedStatement[] = [];
    for (const [currency, rows] of byCurrency) {
      statements.push(...(await this.conversionStatements(rows, null, currency, { pendingOnly: true })));
    }
    await this.db.batch(statements);
  }

  /**
   * Statements that put every expense of `group` into `currency`, for when the
   * group's currency changes. They only apply while `guard` holds.
   */
  private async reconvert(group: GroupRow, currency: string, guard: Guard): Promise<D1PreparedStatement[]> {
    const { results } = await this.db
      .prepare("SELECT id, currency, amount, date, rate, rate_custom FROM expenses WHERE group_id = ? AND deleted_at IS NULL")
      .bind(group.id)
      .all<ConversionRow>();
    return this.conversionStatements(results, group.default_currency, currency, { guard });
  }

  /**
   * Rates and group-currency amounts for `rows` in currency `to`. Market rates
   * come from each expense's date. A typed rate (into the old currency `from`)
   * is kept and carried over at that date's market rate between the two
   * group currencies. `pendingOnly` leaves alone expenses that were converted
   * in the meantime (by a currency change, say).
   */
  private async conversionStatements(
    rows: ConversionRow[],
    from: string | null,
    to: string,
    options: { guard?: Guard; pendingOnly?: boolean }
  ): Promise<D1PreparedStatement[]> {
    if (rows.length === 0) return [];
    const custom = (row: ConversionRow) => from !== null && row.rate_custom === 1 && row.rate !== null && row.currency !== to;
    await this.rates.prefetch(rows.filter((row) => row.currency !== to).map((row) => row.date));
    const { payers, splits } = await this.lines(rows.map((row) => row.id));
    const expenses: Record<string, { rate: string | null; custom: number; total: number }> = {};
    const payerAmounts: Record<string, Record<string, number>> = {};
    const splitAmounts: Record<string, Record<string, number>> = {};
    for (const row of rows) {
      let rate: string | null = null;
      if (custom(row)) {
        rate = rateString(Number(row.rate) * Number(await this.rates.rate(from!, to, row.date)));
      } else if (row.currency !== to) {
        rate = await this.rates.rate(row.currency, to, row.date);
      }
      const p = payers.get(row.id) ?? [];
      const s = splits.get(row.id) ?? [];
      const g = toGroupCurrency(row.amount, p.map((l) => l.amount), s.map((l) => l.amount), row.currency, to, rate);
      expenses[row.id] = { rate, custom: custom(row) ? 1 : 0, total: g.total };
      payerAmounts[row.id] = Object.fromEntries(p.map((l, i) => [l.member_id, g.payers[i]]));
      splitAmounts[row.id] = Object.fromEntries(s.map((l, i) => [l.member_id, g.splits[i]]));
    }
    // Three set-based updates per chunk, whatever the number of expenses: IDs
    // are [a-z0-9_] only, so they're safe inside a JSON path. The lines go
    // before their expenses, whose group_amount tells pendingOnly what is
    // still unconverted. A guard's plain ? parameters come after ?1.
    const { guard, pendingOnly } = options;
    const pendingLines = pendingOnly ? " AND expense_id IN (SELECT id FROM expenses WHERE group_amount IS NULL)" : "";
    const statements: D1PreparedStatement[] = [];
    const ids = Object.keys(expenses);
    for (let start = 0; start < ids.length; start += 500) {
      const chunk = ids.slice(start, start + 500);
      const pick = <T>(all: Record<string, T>) => JSON.stringify(Object.fromEntries(chunk.map((id) => [id, all[id]])));
      statements.push(
        this.db
          .prepare(
            `UPDATE expense_payers SET group_amount = json_extract(?1, '$."' || expense_id || '"."' || member_id || '"')
             WHERE expense_id IN (SELECT key FROM json_each(?1))${pendingLines}${and(guard)}`
          )
          .bind(pick(payerAmounts), ...params(guard)),
        this.db
          .prepare(
            `UPDATE expense_splits SET group_amount = json_extract(?1, '$."' || expense_id || '"."' || member_id || '"')
             WHERE expense_id IN (SELECT key FROM json_each(?1))${pendingLines}${and(guard)}`
          )
          .bind(pick(splitAmounts), ...params(guard)),
        this.db
          .prepare(
            `UPDATE expenses SET rate = json_extract(?1, '$."' || id || '".rate'),
               rate_custom = json_extract(?1, '$."' || id || '".custom'),
               group_amount = json_extract(?1, '$."' || id || '".total')
             WHERE id IN (SELECT key FROM json_each(?1))${pendingOnly ? " AND group_amount IS NULL" : ""}${and(guard)}`
          )
          .bind(pick(expenses), ...params(guard))
      );
    }
    return statements;
  }

  /** The market rate, for previews before saving: units of `to` per unit of `from` on `date`. */
  async marketRate(fromInput: unknown, toInput: unknown, dateInput?: unknown): Promise<{ from: string; to: string; date: string; rate: string }> {
    const from = normalizeCurrency(fromInput);
    const to = normalizeCurrency(toInput);
    const date = dateInput ? String(dateInput) : today(this.actor.timeZone);
    if (!isDate(date)) throw new ApiError(400, "invalid_date", "date must be YYYY-MM-DD.");
    return { from, to, date, rate: await this.rates.rate(from, to, date) };
  }

  /**
   * The group-currency side of a resolved expense: its rate (typed now, typed
   * before and kept, or the market rate of its date) and its amounts.
   */
  private async inGroupCurrency<T extends Resolved>(
    group: GroupRow,
    r: T,
    rateInput: unknown,
    existing: ExpenseView | null
  ): Promise<InGroupCurrency<T>> {
    const to = group.default_currency;
    let rate: string | null = null;
    let custom = false;
    if (r.currency !== to) {
      if (rateInput !== undefined && rateInput !== null && rateInput !== "") {
        rate = parseRate(rateInput);
        custom = true;
      } else if (rateInput === undefined && existing?.custom_rate && existing.currency === r.currency && existing.rate) {
        rate = existing.rate;
        custom = true;
      } else {
        rate = await this.rates.rate(r.currency, to, r.date);
      }
    }
    const g = toGroupCurrency(r.amount, r.payers.map((p) => p.amount), r.splits.map((s) => s.amount), r.currency, to, rate);
    return {
      ...r,
      rate,
      custom,
      groupAmount: g.total,
      payers: r.payers.map((p, i) => ({ ...p, group_amount: g.payers[i] })),
      splits: r.splits.map((s, i) => ({ ...s, group_amount: g.splits[i] })),
    };
  }

  async listGroups(): Promise<GroupSummaryView[]> {
    await this.convertPending();
    const [groups, mine] = await this.db.batch<Record<string, unknown>>([
      this.db
        .prepare(
          `SELECT g.*, m.id AS my_member_id,
             (SELECT COUNT(*) FROM members c WHERE c.group_id = g.id AND c.left_at IS NULL) AS member_count
           FROM members m JOIN groups g ON g.id = m.group_id
           WHERE m.user_id = ? AND m.left_at IS NULL AND g.archived_at IS NULL
           ORDER BY (g.kind = 'personal') DESC, g.updated_at DESC`
        )
        .bind(this.actor.userId),
      this.db
        .prepare(
          `SELECT e.group_id AS group_id, SUM(x.amount) AS net
           FROM (
             SELECT expense_id, group_amount AS amount FROM expense_payers
               WHERE member_id IN (SELECT id FROM members WHERE user_id = ?1 AND left_at IS NULL)
             UNION ALL
             SELECT expense_id, -group_amount FROM expense_splits
               WHERE member_id IN (SELECT id FROM members WHERE user_id = ?1 AND left_at IS NULL)
           ) x JOIN expenses e ON e.id = x.expense_id
           WHERE e.deleted_at IS NULL
           GROUP BY e.group_id`
        )
        .bind(this.actor.userId),
    ]);
    const balances = new Map((mine.results as { group_id: string; net: number }[]).map((row) => [row.group_id, row.net]));
    return (groups.results as unknown as (GroupRow & { my_member_id: string; member_count: number })[]).map((row) =>
      this.summaryView(row, row.my_member_id, row.member_count, balances.get(row.id))
    );
  }

  private summaryView(group: GroupRow, myMemberId: string, memberCount: number, myBalance?: number): GroupSummaryView {
    return {
      id: group.id,
      name: group.name,
      emoji: group.emoji,
      kind: group.kind,
      default_currency: group.default_currency,
      simplify_debts: group.simplify_debts === 1,
      my_member_id: myMemberId,
      my_balance: group.kind === "personal" ? [] : money(myBalance, group.default_currency),
      member_count: memberCount,
      updated_at: group.updated_at,
    };
  }

  async getGroup(groupId: string): Promise<GroupView> {
    const { group, me } = await this.access(groupId);
    await this.convertPending(groupId);
    const [members, balances] = await Promise.all([this.members(groupId), this.balances(groupId)]);
    let transfers: Transfer[] = [];
    if (group.kind === "shared") {
      transfers =
        group.simplify_debts === 1 ? simplify(balances, group.default_currency) : pairwise(await this.entries(group));
    }
    const active = members.filter((m) => m.left_at === null).length;
    return {
      ...this.summaryView(group, me.id, active, balances.get(me.id)),
      members: members.map((m) => this.memberView(m)),
      balances: members.map((m) => ({
        member_id: m.id,
        balance: group.kind === "personal" ? [] : money(balances.get(m.id), group.default_currency),
      })),
      settlements: transfers.map((t) => ({
        from_member_id: t.from,
        to_member_id: t.to,
        currency: t.currency,
        amount: fromMinor(t.amount, t.currency),
      })),
      created_at: group.created_at,
    };
  }

  async createGroup(input: { name?: unknown; emoji?: unknown; default_currency?: unknown; members?: unknown[] }): Promise<GroupView> {
    const user = await this.user();
    const name = cleanText(input.name, "name", 60);
    const emoji = input.emoji ? cleanText(input.emoji, "emoji", 16) : null;
    const currency = input.default_currency ? normalizeCurrency(input.default_currency) : user.default_currency;
    const others = (input.members ?? []).map((m) => cleanText(m, "member name", 60));
    if (others.length > 50) throw new ApiError(400, "too_many_members", "A group can start with at most 50 people.");
    const groupId = newId("grp");
    const ts = now();
    const statements = [
      this.db
        .prepare(
          "INSERT INTO groups (id, kind, name, emoji, default_currency, simplify_debts, created_by, created_at, updated_at) VALUES (?, 'shared', ?, ?, ?, 1, ?, ?, ?)"
        )
        .bind(groupId, name, emoji, currency, user.id, ts, ts),
      this.db
        .prepare("INSERT INTO members (id, group_id, user_id, name, position, created_at) VALUES (?, ?, ?, ?, 0, ?)")
        .bind(newId("mem"), groupId, user.id, user.name, ts),
      ...others.map((other, index) =>
        this.db
          .prepare("INSERT INTO members (id, group_id, user_id, name, position, created_at) VALUES (?, ?, NULL, ?, ?, ?)")
          .bind(newId("mem"), groupId, other, index + 1, ts)
      ),
      await this.activityStatement(groupId, "group.created", { group_name: name }),
    ];
    await this.db.batch(statements);
    return this.getGroup(groupId);
  }

  async updateGroup(
    groupId: string,
    patch: { name?: unknown; emoji?: unknown; default_currency?: unknown; simplify_debts?: unknown }
  ): Promise<GroupView> {
    await retry(async () => {
      const { group } = await this.access(groupId, { write: true });
      const name = patch.name === undefined ? group.name : cleanText(patch.name, "name", 60);
      const emoji = patch.emoji === undefined ? group.emoji : patch.emoji ? cleanText(patch.emoji, "emoji", 16) : null;
      const currency = patch.default_currency === undefined ? group.default_currency : normalizeCurrency(patch.default_currency);
      const simplifyDebts = patch.simplify_debts === undefined ? group.simplify_debts : patch.simplify_debts ? 1 : 0;
      // A new currency converts the expenses as read here, so an expense written meanwhile starts over.
      const guard = currency === group.default_currency ? undefined : unchanged(group);
      const results = await this.db.batch([
        ...(guard ? await this.reconvert(group, currency, guard) : []),
        await this.activityStatement(groupId, "group.updated", { group_name: name }, null, guard),
        this.db
          .prepare(`UPDATE groups SET name = ?, emoji = ?, default_currency = ?, simplify_debts = ?, updated_at = ? WHERE id = ?${and(guard)}`)
          .bind(name, emoji, currency, simplifyDebts, now(), groupId, ...params(guard)),
      ]);
      return results[results.length - 1].meta.changes ? true : undefined;
    });
    return this.getGroup(groupId);
  }

  async archiveGroup(groupId: string): Promise<void> {
    const { group } = await this.access(groupId, { write: true });
    if (group.kind === "personal") throw new ApiError(400, "personal_group", "Your personal ledger cannot be deleted.");
    const ts = now();
    await this.db.prepare("UPDATE groups SET archived_at = ?, updated_at = ? WHERE id = ?").bind(ts, ts, groupId).run();
  }

  async addMember(groupId: string, nameInput: unknown): Promise<MemberView> {
    const { group } = await this.access(groupId, { write: true });
    if (group.kind === "personal") throw new ApiError(400, "personal_group", "Your personal ledger is just for you.");
    const name = cleanText(nameInput, "name", 60);
    const id = newId("mem");
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO members (id, group_id, user_id, name, position, created_at)
           VALUES (?, ?, NULL, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM members WHERE group_id = ?), ?)`
        )
        .bind(id, groupId, name, groupId, now()),
      this.db.prepare("UPDATE groups SET updated_at = ? WHERE id = ?").bind(now(), groupId),
      await this.activityStatement(groupId, "member.added", { member_name: name }),
    ]);
    const row = await this.db.prepare("SELECT * FROM members WHERE id = ?").bind(id).first<MemberRow>();
    return this.memberView(row!);
  }

  async renameMember(groupId: string, memberId: string, nameInput: unknown): Promise<MemberView> {
    await this.access(groupId, { write: true });
    const name = cleanText(nameInput, "name", 60);
    const result = await this.db.prepare("UPDATE members SET name = ? WHERE id = ? AND group_id = ?").bind(name, memberId, groupId).run();
    if (!result.meta.changes) throw notFound("Member");
    const row = await this.db.prepare("SELECT * FROM members WHERE id = ?").bind(memberId).first<MemberRow>();
    return this.memberView(row!);
  }

  async removeMember(groupId: string, memberId: string): Promise<void> {
    const { me } = await this.access(groupId, { write: true });
    if (memberId === me.id) throw new ApiError(400, "use_leave", "Use leave to leave a group yourself.");
    const member = await this.db
      .prepare("SELECT * FROM members WHERE id = ? AND group_id = ?")
      .bind(memberId, groupId)
      .first<MemberRow>();
    if (!member) throw notFound("Member");
    // Checked inside the batch: an expense with them that lands first would
    // otherwise lose its lines to the cascade.
    const unused: Guard = {
      sql: `EXISTS (SELECT 1 FROM members WHERE id = ?)
        AND NOT EXISTS (SELECT 1 FROM expense_payers WHERE member_id = ?)
        AND NOT EXISTS (SELECT 1 FROM expense_splits WHERE member_id = ?)`,
      params: [memberId, memberId, memberId],
    };
    const results = await this.db.batch([
      this.db.prepare(`UPDATE groups SET updated_at = ? WHERE id = ?${and(unused)}`).bind(now(), groupId, ...params(unused)),
      await this.activityStatement(groupId, "member.removed", { member_name: member.name }, null, unused),
      this.db.prepare(`DELETE FROM members WHERE id = ?${and(unused)}`).bind(memberId, ...params(unused)),
    ]);
    if (!results[2].meta.changes) {
      const still = await this.db.prepare("SELECT 1 FROM members WHERE id = ?").bind(memberId).first();
      if (!still) throw notFound("Member");
      throw new ApiError(409, "member_in_use", `${member.name} appears in expenses, so they can't be removed. Delete or edit those first.`);
    }
  }

  async leaveGroup(groupId: string): Promise<void> {
    const { group, me } = await this.access(groupId);
    if (group.kind === "personal") throw new ApiError(400, "personal_group", "You can't leave your personal ledger.");
    await this.convertPending(groupId);
    // The balance is checked inside the batch, so an expense that lands first can't leave them owing.
    const settled: Guard = {
      sql: `EXISTS (SELECT 1 FROM members WHERE id = ? AND left_at IS NULL)
        AND (SELECT COALESCE(SUM(x.amount), 0) FROM (
          SELECT expense_id, group_amount AS amount FROM expense_payers WHERE member_id = ?
          UNION ALL
          SELECT expense_id, -group_amount FROM expense_splits WHERE member_id = ?
        ) x JOIN expenses e ON e.id = x.expense_id WHERE e.deleted_at IS NULL) = 0`,
      params: [me.id, me.id, me.id],
    };
    const results = await this.db.batch([
      await this.activityStatement(groupId, "member.removed", { member_name: me.name, left: true }, null, settled),
      this.db.prepare(`UPDATE members SET left_at = ? WHERE id = ?${and(settled)}`).bind(now(), me.id, ...params(settled)),
    ]);
    if (!results[1].meta.changes) {
      throw new ApiError(409, "unsettled", "Settle up before leaving: your balance in this group isn't zero.");
    }
  }

  // ----- invites -----------------------------------------------------------

  async createInvite(groupId: string, memberId?: string | null): Promise<{ code: string; url: string; expires_at: string }> {
    const { group } = await this.access(groupId, { write: true });
    if (group.kind === "personal") throw new ApiError(400, "personal_group", "Your personal ledger is just for you.");
    if (memberId) {
      const member = await this.db
        .prepare("SELECT * FROM members WHERE id = ? AND group_id = ? AND user_id IS NULL AND left_at IS NULL")
        .bind(memberId, groupId)
        .first<MemberRow>();
      if (!member) throw new ApiError(400, "not_claimable", "Only people without an account can be invited to take over a spot.");
    }
    const code = newCode(10);
    const ts = now();
    const expires = addDays(ts, INVITE_DAYS);
    await this.db
      .prepare("INSERT INTO invites (code, group_id, member_id, created_by, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?)")
      .bind(code, groupId, memberId ?? null, this.actor.userId, ts, expires)
      .run();
    return { code, url: `${this.env.PUBLIC_URL}/join/${code}`, expires_at: expires };
  }

  private async invite(code: string): Promise<{ code: string; group_id: string; member_id: string | null; expires_at: string }> {
    const invite = await this.db
      .prepare("SELECT code, group_id, member_id, expires_at FROM invites WHERE code = ?")
      .bind(code.trim().toUpperCase())
      .first<{ code: string; group_id: string; member_id: string | null; expires_at: string }>();
    if (!invite) throw notFound("Invite");
    if (invite.expires_at < now()) throw new ApiError(410, "invite_expired", "This invite has expired. Ask for a new link.");
    return invite;
  }

  async previewInvite(code: string): Promise<{
    group: { id: string; name: string; emoji: string | null; member_count: number };
    claimable: MemberView[];
    already_member: boolean;
  }> {
    const invite = await this.invite(code);
    const group = await this.db
      .prepare("SELECT * FROM groups WHERE id = ? AND archived_at IS NULL")
      .bind(invite.group_id)
      .first<GroupRow>();
    if (!group) throw notFound("Group");
    const members = (await this.members(group.id)).filter((m) => m.left_at === null);
    const claimable = members.filter((m) => m.user_id === null && (!invite.member_id || m.id === invite.member_id));
    return {
      group: { id: group.id, name: group.name, emoji: group.emoji, member_count: members.length },
      claimable: claimable.map((m) => this.memberView(m)),
      already_member: members.some((m) => m.user_id === this.actor.userId),
    };
  }

  async acceptInvite(code: string, memberId?: string | null): Promise<GroupView> {
    const invite = await this.invite(code);
    const preview = await this.previewInvite(code);
    if (preview.already_member) return this.getGroup(invite.group_id);
    const user = await this.user();
    const target = invite.member_id ?? memberId ?? null;
    const ts = now();
    let memberName = user.name;
    // `join` makes the caller a member and goes last; `guard` holds until it
    // has run, so if someone took the spot (or this same join went through)
    // in the meantime, nothing is written.
    let guard: Guard;
    let join: D1PreparedStatement;
    if (target) {
      const member = preview.claimable.find((m) => m.id === target);
      if (!member) throw new ApiError(400, "not_claimable", "That spot was already taken. Join as yourself instead.");
      memberName = member.name;
      guard = { sql: "EXISTS (SELECT 1 FROM members WHERE id = ? AND user_id IS NULL AND left_at IS NULL)", params: [target] };
      join = this.db.prepare(`UPDATE members SET user_id = ? WHERE id = ?${and(guard)}`).bind(user.id, target, ...params(guard));
    } else {
      // Someone who left and comes back gets their old spot and history back.
      const previous = await this.db
        .prepare("SELECT * FROM members WHERE group_id = ? AND user_id = ? AND left_at IS NOT NULL")
        .bind(invite.group_id, user.id)
        .first<MemberRow>();
      if (previous) {
        memberName = previous.name;
        guard = { sql: "EXISTS (SELECT 1 FROM members WHERE id = ? AND left_at IS NOT NULL)", params: [previous.id] };
        join = this.db.prepare(`UPDATE members SET left_at = NULL WHERE id = ?${and(guard)}`).bind(previous.id, ...params(guard));
      } else {
        guard = { sql: "NOT EXISTS (SELECT 1 FROM members WHERE group_id = ? AND user_id = ?)", params: [invite.group_id, user.id] };
        join = this.db
          .prepare(
            `INSERT INTO members (id, group_id, user_id, name, position, created_at)
             ${values("?, ?, ?, ?, (SELECT COALESCE(MAX(position), 0) + 1 FROM members WHERE group_id = ?), ?", guard)}`
          )
          .bind(newId("mem"), invite.group_id, user.id, user.name, invite.group_id, ts, ...params(guard));
      }
    }
    const statements: D1PreparedStatement[] = [];
    if (invite.member_id) {
      statements.push(this.db.prepare(`DELETE FROM invites WHERE code = ?${and(guard)}`).bind(invite.code, ...params(guard)));
    }
    statements.push(
      this.db.prepare(`UPDATE groups SET updated_at = ? WHERE id = ?${and(guard)}`).bind(ts, invite.group_id, ...params(guard)),
      await this.activityStatement(invite.group_id, "member.joined", { member_name: memberName }, null, guard),
      join
    );
    const results = await this.db.batch(statements);
    if (target && !results[results.length - 1].meta.changes) {
      throw new ApiError(409, "not_claimable", "That spot was just taken. Join as yourself instead.");
    }
    return this.getGroup(invite.group_id);
  }

  // ----- expenses ----------------------------------------------------------

  private async lines(expenseIds: string[]): Promise<{ payers: Map<string, LineRow[]>; splits: Map<string, LineRow[]> }> {
    const payers = new Map<string, LineRow[]>();
    const splits = new Map<string, LineRow[]>();
    if (expenseIds.length === 0) return { payers, splits };
    const ids = JSON.stringify(expenseIds);
    const [p, s] = await this.db.batch<LineRow>([
      this.db
        .prepare("SELECT * FROM expense_payers WHERE expense_id IN (SELECT value FROM json_each(?)) ORDER BY position")
        .bind(ids),
      this.db
        .prepare("SELECT * FROM expense_splits WHERE expense_id IN (SELECT value FROM json_each(?)) ORDER BY position")
        .bind(ids),
    ]);
    for (const row of p.results) payers.set(row.expense_id, [...(payers.get(row.expense_id) ?? []), row]);
    for (const row of s.results) splits.set(row.expense_id, [...(splits.get(row.expense_id) ?? []), row]);
    return { payers, splits };
  }

  private expenseView(row: ExpenseRow, payers: LineRow[], splits: LineRow[], myMemberId: string | null, groupCurrency: string): ExpenseView {
    const c = row.currency;
    const paid = myMemberId ? payers.filter((p) => p.member_id === myMemberId).reduce((a, p) => a + p.amount, 0) : 0;
    const owed = myMemberId ? splits.filter((s) => s.member_id === myMemberId).reduce((a, s) => a + s.amount, 0) : 0;
    return {
      id: row.id,
      group_id: row.group_id,
      kind: row.kind,
      description: row.description,
      category: row.category,
      currency: c,
      amount: fromMinor(row.amount, c),
      rate: row.rate,
      custom_rate: row.rate_custom === 1,
      group_currency: groupCurrency,
      group_amount: fromMinor(row.group_amount ?? 0, groupCurrency),
      date: row.date,
      note: row.note,
      paid_by: payers.map((p) => ({ member_id: p.member_id, amount: fromMinor(p.amount, c) })),
      split: {
        method: row.split_method,
        lines: splits.map((s) => ({ member_id: s.member_id, value: s.value ?? null, amount: fromMinor(s.amount, c) })),
      },
      my_share: myMemberId ? fromMinor(owed, c) : null,
      my_net: myMemberId ? fromMinor(paid - owed, c) : null,
      created_by: {
        user_id: row.created_by,
        user_name: row.created_by_name ?? FORMER_USER,
        via: row.created_via,
        agent_name: row.created_agent,
      },
      updated_by: row.updated_via
        ? {
            user_id: row.updated_by,
            user_name: row.updated_by_name ?? FORMER_USER,
            via: row.updated_via,
            agent_name: row.updated_agent,
          }
        : null,
      created_at: row.created_at,
      updated_at: row.updated_at,
    };
  }

  private static readonly EXPENSE_SELECT = `SELECT e.*, cu.name AS created_by_name, uu.name AS updated_by_name
    FROM expenses e LEFT JOIN users cu ON cu.id = e.created_by LEFT JOIN users uu ON uu.id = e.updated_by`;

  async listExpenses(groupId: string, filters: ExpenseFilters = {}): Promise<{ expenses: ExpenseView[]; next: string | null }> {
    const { group, me } = await this.access(groupId);
    await this.convertPending(groupId);
    const limit = pageSize(filters.limit);
    const where = ["e.group_id = ?", "e.deleted_at IS NULL"];
    const params: unknown[] = [groupId];
    if (filters.q) {
      const like = `%${String(filters.q).replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
      where.push("(e.description LIKE ? ESCAPE '\\' OR e.note LIKE ? ESCAPE '\\')");
      params.push(like, like);
    }
    if (filters.category) {
      where.push("e.category = ?");
      params.push(filters.category);
    }
    if (filters.from) {
      if (!isDate(filters.from)) throw new ApiError(400, "invalid_date", "from must be YYYY-MM-DD.");
      where.push("e.date >= ?");
      params.push(filters.from);
    }
    if (filters.to) {
      if (!isDate(filters.to)) throw new ApiError(400, "invalid_date", "to must be YYYY-MM-DD.");
      where.push("e.date <= ?");
      params.push(filters.to);
    }
    if (filters.before) {
      const [date, createdAt, id] = decodeCursor(filters.before, 3);
      where.push("(e.date, e.created_at, e.id) < (?, ?, ?)");
      params.push(date, createdAt, id);
    }
    const { results } = await this.db
      .prepare(`${Ledger.EXPENSE_SELECT} WHERE ${where.join(" AND ")} ORDER BY e.date DESC, e.created_at DESC, e.id DESC LIMIT ?`)
      .bind(...params, limit + 1)
      .all<ExpenseRow>();
    const page = results.slice(0, limit);
    const { payers, splits } = await this.lines(page.map((r) => r.id));
    const last = page[page.length - 1];
    return {
      expenses: page.map((row) =>
        this.expenseView(row, payers.get(row.id) ?? [], splits.get(row.id) ?? [], me.id, group.default_currency)
      ),
      next: results.length > limit && last ? encodeCursor([last.date, last.created_at, last.id]) : null,
    };
  }

  /** The expense row, checked to be in a group the caller belongs to. */
  private async expenseRow(expenseId: string): Promise<{ row: ExpenseRow; group: GroupRow; me: MemberRow }> {
    const row = await this.db
      .prepare(`${Ledger.EXPENSE_SELECT} WHERE e.id = ? AND e.deleted_at IS NULL`)
      .bind(expenseId)
      .first<ExpenseRow>();
    if (!row) throw notFound("Expense");
    try {
      const { group, me } = await this.access(row.group_id);
      return { row, group, me };
    } catch {
      throw notFound("Expense");
    }
  }

  async getExpense(expenseId: string): Promise<ExpenseView> {
    let { row, group, me } = await this.expenseRow(expenseId);
    if (row.group_amount === null) {
      await this.convertPending(group.id);
      ({ row, group, me } = await this.expenseRow(expenseId));
    }
    const { payers, splits } = await this.lines([row.id]);
    return this.expenseView(row, payers.get(row.id) ?? [], splits.get(row.id) ?? [], me.id, group.default_currency);
  }

  /** Validate an expense against the group, filling gaps from `existing` (edits) or defaults (new). */
  private resolveExpense(
    group: GroupRow,
    me: MemberRow,
    members: MemberRow[],
    input: ExpenseInput,
    existing: ExpenseView | null
  ) {
    const description = cleanText(input.description ?? existing?.description, "description", 200);
    const currency = normalizeCurrency(input.currency ?? existing?.currency ?? group.default_currency);
    const amount = toMinor(input.amount ?? existing?.amount, currency);
    const category = String(input.category ?? existing?.category ?? "general").trim().toLowerCase();
    if (!(CATEGORIES as readonly string[]).includes(category)) {
      throw new ApiError(400, "invalid_category", `Unknown category "${category}". Use one of: ${CATEGORIES.join(", ")}.`);
    }
    const date = String(input.date ?? existing?.date ?? today(this.actor.timeZone));
    if (!isDate(date)) throw new ApiError(400, "invalid_date", "date must be YYYY-MM-DD.");
    const note = cleanText(input.note ?? existing?.note ?? "", "note", 1000, { allowEmpty: true });

    const known = new Map(members.map((m) => [m.id, m]));
    const active = members.filter((m) => m.left_at === null);
    const check = (memberId: string, role: string) => {
      if (!known.has(memberId)) throw new ApiError(400, "unknown_member", `${role} ${memberId} is not in this group.`);
    };

    const payerInput: PayerInput[] =
      input.paid_by ??
      (existing
        ? existing.paid_by.length === 1
          ? [{ member_id: existing.paid_by[0].member_id }]
          : existing.paid_by
        : [{ member_id: me.id }]);
    payerInput.forEach((p) => check(p.member_id, "Payer"));
    const payers = resolvePayers(amount, currency, payerInput);

    const method = String(input.split?.method ?? existing?.split.method ?? "equal") as SplitMethod;
    if (!SPLIT_METHODS.includes(method)) {
      throw new ApiError(400, "invalid_split", `split.method must be one of ${SPLIT_METHODS.join(", ")}.`);
    }
    const lineInput: SplitLineInput[] =
      input.split?.lines ??
      (existing && (!input.split?.method || input.split.method === existing.split.method)
        ? existing.split.lines.map((l) => ({ member_id: l.member_id, value: l.value ?? undefined }))
        : active.map((m) => ({ member_id: m.id })));
    lineInput.forEach((l) => check(l.member_id, "Split member"));
    const splits = resolveSplit(amount, currency, method, lineInput);

    return { description, currency, amount, category, date, note, method, payers, splits };
  }

  private lineStatements(expenseId: string, resolved: InGroupCurrency<Resolved>, guard?: Guard): D1PreparedStatement[] {
    return [
      ...resolved.payers.map((p, i) =>
        this.db
          .prepare(`INSERT INTO expense_payers (expense_id, member_id, position, amount, group_amount) ${values("?, ?, ?, ?, ?", guard)}`)
          .bind(expenseId, p.member_id, i, p.amount, p.group_amount, ...params(guard))
      ),
      ...resolved.splits.map((s, i) =>
        this.db
          .prepare(
            `INSERT INTO expense_splits (expense_id, member_id, position, value, amount, group_amount) ${values("?, ?, ?, ?, ?, ?", guard)}`
          )
          .bind(expenseId, s.member_id, i, s.value, s.amount, s.group_amount, ...params(guard))
      ),
    ];
  }

  async createExpense(groupId: string, input: ExpenseInput): Promise<ExpenseView> {
    const created = await retry(async () => {
      const { group, me } = await this.access(groupId, { write: true });
      const members = await this.members(groupId);
      const r = await this.inGroupCurrency(group, this.resolveExpense(group, me, members, input, null), input.rate, null);
      const id = newId("exp");
      const ts = now();
      const guard = stillValid(group, r);
      const [inserted] = await this.db.batch([
        this.db
          .prepare(
            `INSERT INTO expenses (id, group_id, kind, description, category, currency, amount, rate, rate_custom, group_amount,
               date, note, split_method, created_by, created_via, created_agent, created_at, updated_at)
             ${values("?, ?, 'expense', ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?", guard)}`
          )
          .bind(
            id,
            groupId,
            r.description,
            r.category,
            r.currency,
            r.amount,
            r.rate,
            r.custom ? 1 : 0,
            r.groupAmount,
            r.date,
            r.note,
            r.method,
            this.actor.userId,
            this.actor.via,
            this.actor.agentName,
            ts,
            ts,
            ...params(guard)
          ),
        ...this.lineStatements(id, r, guard),
        this.db.prepare(`UPDATE groups SET updated_at = ? WHERE id = ?${and(guard)}`).bind(ts, groupId, ...params(guard)),
        await this.activityStatement(
          groupId,
          "expense.created",
          { description: r.description, amount: r.amount, currency: r.currency },
          id,
          guard
        ),
      ]);
      return inserted.meta.changes ? id : undefined;
    });
    return this.getExpense(created);
  }

  async updateExpense(expenseId: string, input: ExpenseInput): Promise<ExpenseView> {
    await retry(async () => {
      const { row, group, me } = await this.expenseRow(expenseId);
      if (group.archived_at) throw new ApiError(409, "archived", "This group was deleted.");
      const existing = await this.getExpense(expenseId);
      const members = await this.members(group.id);
      // A payment keeps its shape: one payer, one receiver, the same amount on both sides.
      const resolved =
        row.kind === "payment"
          ? this.resolvePayment(group, members, {
              from_member_id: input.paid_by?.[0]?.member_id ?? existing.paid_by[0].member_id,
              to_member_id: input.split?.lines?.[0]?.member_id ?? existing.split.lines[0].member_id,
              amount: input.amount ?? existing.amount,
              currency: input.currency ?? existing.currency,
              date: input.date ?? existing.date,
              note: input.note ?? existing.note,
            })
          : this.resolveExpense(group, me, members, input, existing);
      const r = await this.inGroupCurrency(group, resolved, input.rate, existing);
      const ts = now();
      const guard = stillValid(group, r);
      const [updated] = await this.db.batch([
        this.db
          .prepare(
            `UPDATE expenses SET description = ?, category = ?, currency = ?, amount = ?, rate = ?, rate_custom = ?, group_amount = ?,
               date = ?, note = ?, split_method = ?, updated_by = ?, updated_via = ?, updated_agent = ?, updated_at = ? WHERE id = ?${and(guard)}`
          )
          .bind(
            r.description,
            r.category,
            r.currency,
            r.amount,
            r.rate,
            r.custom ? 1 : 0,
            r.groupAmount,
            r.date,
            r.note,
            r.method,
            this.actor.userId,
            this.actor.via,
            this.actor.agentName,
            ts,
            expenseId,
            ...params(guard)
          ),
        this.db.prepare(`DELETE FROM expense_payers WHERE expense_id = ?${and(guard)}`).bind(expenseId, ...params(guard)),
        this.db.prepare(`DELETE FROM expense_splits WHERE expense_id = ?${and(guard)}`).bind(expenseId, ...params(guard)),
        ...this.lineStatements(expenseId, r, guard),
        this.db.prepare(`UPDATE groups SET updated_at = ? WHERE id = ?${and(guard)}`).bind(ts, group.id, ...params(guard)),
        await this.activityStatement(
          group.id,
          "expense.updated",
          { description: r.description, amount: r.amount, currency: r.currency },
          expenseId,
          guard
        ),
      ]);
      return updated.meta.changes ? true : undefined;
    });
    return this.getExpense(expenseId);
  }

  /** Soft-deletes the expense; returns its group's ID. */
  async deleteExpense(expenseId: string): Promise<string> {
    const { row, group } = await this.expenseRow(expenseId);
    if (group.archived_at) throw new ApiError(409, "archived", "This group was deleted.");
    const ts = now();
    await this.db.batch([
      this.db.prepare("UPDATE expenses SET deleted_at = ?, updated_at = ? WHERE id = ?").bind(ts, ts, expenseId),
      this.db.prepare("UPDATE groups SET updated_at = ? WHERE id = ?").bind(ts, group.id),
      await this.activityStatement(
        group.id,
        "expense.deleted",
        { description: row.description, amount: row.amount, currency: row.currency },
        expenseId
      ),
    ]);
    return group.id;
  }

  private resolvePayment(group: GroupRow, members: MemberRow[], input: PaymentInput) {
    const known = new Map(members.map((m) => [m.id, m]));
    const from = known.get(input.from_member_id);
    const to = known.get(input.to_member_id);
    if (!from) throw new ApiError(400, "unknown_member", `Payer ${input.from_member_id} is not in this group.`);
    if (!to) throw new ApiError(400, "unknown_member", `Receiver ${input.to_member_id} is not in this group.`);
    if (from.id === to.id) throw new ApiError(400, "invalid_payment", "Someone can't pay themselves.");
    const currency = normalizeCurrency(input.currency ?? group.default_currency);
    const amount = toMinor(input.amount, currency);
    const date = String(input.date ?? today(this.actor.timeZone));
    if (!isDate(date)) throw new ApiError(400, "invalid_date", "date must be YYYY-MM-DD.");
    const note = cleanText(input.note ?? "", "note", 1000, { allowEmpty: true });
    return {
      description: "Payment",
      category: "payment",
      currency,
      amount,
      date,
      note,
      method: "exact" as SplitMethod,
      payers: [{ member_id: from.id, amount }],
      splits: [{ member_id: to.id, value: fromMinor(amount, currency), amount }],
      fromName: from.name,
      toName: to.name,
    };
  }

  async recordPayment(groupId: string, input: PaymentInput): Promise<ExpenseView> {
    const created = await retry(async () => {
      const { group } = await this.access(groupId, { write: true });
      if (group.kind === "personal") throw new ApiError(400, "personal_group", "Payments are between people in a shared group.");
      const r = await this.inGroupCurrency(group, this.resolvePayment(group, await this.members(groupId), input), input.rate, null);
      const id = newId("exp");
      const ts = now();
      const guard = stillValid(group, r);
      const [inserted] = await this.db.batch([
        this.db
          .prepare(
            `INSERT INTO expenses (id, group_id, kind, description, category, currency, amount, rate, rate_custom, group_amount,
               date, note, split_method, created_by, created_via, created_agent, created_at, updated_at)
             ${values("?, ?, 'payment', ?, 'payment', ?, ?, ?, ?, ?, ?, ?, 'exact', ?, ?, ?, ?, ?", guard)}`
          )
          .bind(
            id,
            groupId,
            r.description,
            r.currency,
            r.amount,
            r.rate,
            r.custom ? 1 : 0,
            r.groupAmount,
            r.date,
            r.note,
            this.actor.userId,
            this.actor.via,
            this.actor.agentName,
            ts,
            ts,
            ...params(guard)
          ),
        ...this.lineStatements(id, r, guard),
        this.db.prepare(`UPDATE groups SET updated_at = ? WHERE id = ?${and(guard)}`).bind(ts, groupId, ...params(guard)),
        await this.activityStatement(
          groupId,
          "payment.created",
          { from_name: r.fromName, to_name: r.toName, amount: r.amount, currency: r.currency, description: r.description },
          id,
          guard
        ),
      ]);
      return inserted.meta.changes ? id : undefined;
    });
    return this.getExpense(created);
  }

  // ----- activity ----------------------------------------------------------

  private async activityStatement(
    groupId: string,
    action: ActivityAction,
    details: ActivityDetails,
    expenseId: string | null = null,
    guard?: Guard
  ): Promise<D1PreparedStatement> {
    const user = await this.user();
    return this.db
      .prepare(
        `INSERT INTO activity (id, group_id, action, details, actor_user_id, actor_name, via, agent_name, expense_id, created_at)
         ${values("?, ?, ?, ?, ?, ?, ?, ?, ?, ?", guard)}`
      )
      .bind(
        newId("act"),
        groupId,
        action,
        JSON.stringify(details),
        user.id,
        user.name,
        this.actor.via,
        this.actor.agentName,
        expenseId,
        now(),
        ...params(guard)
      );
  }

  async listActivity(options: { limit?: number; before?: string | null; group_id?: string | null } = {}): Promise<{
    activity: ActivityView[];
    next: string | null;
  }> {
    const limit = pageSize(options.limit);
    const where = ["a.group_id IN (SELECT group_id FROM members WHERE user_id = ? AND left_at IS NULL)"];
    const params: unknown[] = [this.actor.userId];
    if (options.group_id) {
      where.push("a.group_id = ?");
      params.push(options.group_id);
    }
    if (options.before) {
      const [createdAt, id] = decodeCursor(options.before, 2);
      where.push("(a.created_at, a.id) < (?, ?)");
      params.push(createdAt, id);
    }
    const { results } = await this.db
      .prepare(
        `SELECT a.*, g.name AS group_name FROM activity a JOIN groups g ON g.id = a.group_id
         WHERE ${where.join(" AND ")} ORDER BY a.created_at DESC, a.id DESC LIMIT ?`
      )
      .bind(...params, limit + 1)
      .all<{
        id: string;
        group_id: string;
        group_name: string;
        action: string;
        details: string;
        actor_user_id: string | null;
        actor_name: string;
        via: "app" | "agent";
        agent_name: string | null;
        expense_id: string | null;
        created_at: string;
      }>();
    const page = results.slice(0, limit);
    const last = page[page.length - 1];
    return {
      activity: page.map((row) => {
        const actor = { name: row.actor_name, via: row.via, agentName: row.agent_name };
        return {
          id: row.id,
          group_id: row.group_id,
          group_name: row.group_name,
          action: row.action,
          summary: renderSummary(row.action, JSON.parse(row.details) as ActivityDetails, actor, this.actor.lang),
          actor: { user_id: row.actor_user_id, user_name: row.actor_name, via: row.via, agent_name: row.agent_name },
          expense_id: row.expense_id,
          created_at: row.created_at,
        };
      }),
      next: results.length > limit && last ? encodeCursor([last.created_at, last.id]) : null,
    };
  }

  // ----- stats -------------------------------------------------------------

  /**
   * Spending by category, month and day, all in one currency (the caller's
   * unless given). scope "me" (default) is the caller's own share across their
   * groups (or one group); scope "group" is everything spent in one group,
   * whoever's share it was. Expenses in the requested currency count as
   * recorded; others count in their group's currency, converted at the market
   * rate of their date when that differs.
   */
  async spending(options: {
    from?: string | null;
    to?: string | null;
    currency?: string | null;
    group_id?: string | null;
    scope?: string | null;
  }) {
    const user = await this.user();
    const currency = options.currency ? normalizeCurrency(options.currency) : user.default_currency;
    const to = options.to ?? today(this.actor.timeZone);
    const from = options.from ?? `${to.slice(0, 7)}-01`;
    if (!isDate(from) || !isDate(to)) throw new ApiError(400, "invalid_date", "from and to must be YYYY-MM-DD.");
    const scope = options.scope === "group" ? "group" : "me";
    if (scope === "group" && !options.group_id) {
      throw new ApiError(400, "invalid_field", "scope=group needs a group_id.");
    }
    const where = ["e.deleted_at IS NULL", "e.kind = 'expense'", "e.date >= ?", "e.date <= ?"];
    const params: unknown[] = [from, to];
    if (scope === "me") {
      where.unshift("m.user_id = ?");
      params.unshift(user.id);
    }
    if (options.group_id) {
      await this.access(options.group_id);
      where.push("e.group_id = ?");
      params.push(options.group_id);
    }
    await this.convertPending(options.group_id ?? undefined);
    const line = scope === "group" ? "e" : "s";
    const query = `SELECT e.category AS category, e.date AS date,
         CASE WHEN e.currency = ? THEN e.currency ELSE g.default_currency END AS currency,
         SUM(CASE WHEN e.currency = ? THEN ${line}.amount ELSE ${line}.group_amount END) AS amount, COUNT(*) AS count
       FROM ${scope === "group" ? "expenses e" : "expense_splits s JOIN expenses e ON e.id = s.expense_id JOIN members m ON m.id = s.member_id"}
       JOIN groups g ON g.id = e.group_id
       WHERE ${where.join(" AND ")}
       GROUP BY 1, 2, 3`;
    const { results } = await this.db
      .prepare(query)
      .bind(currency, currency, ...params)
      .all<{ category: string; date: string; currency: string; amount: number; count: number }>();
    await this.rates.prefetch(results.filter((row) => row.currency !== currency).map((row) => row.date));
    const byCategory = new Map<string, number>();
    const byMonth = new Map<string, number>();
    const byDay = new Map<string, number>();
    let total = 0;
    let count = 0;
    for (const row of results) {
      if (row.currency !== currency) {
        row.amount = convert(row.amount, row.currency, currency, await this.rates.rate(row.currency, currency, row.date));
      }
      total += row.amount;
      count += row.count;
      byCategory.set(row.category, (byCategory.get(row.category) ?? 0) + row.amount);
      byMonth.set(row.date.slice(0, 7), (byMonth.get(row.date.slice(0, 7)) ?? 0) + row.amount);
      byDay.set(row.date, (byDay.get(row.date) ?? 0) + row.amount);
    }
    return {
      currency,
      scope,
      from,
      to,
      total: fromMinor(total, currency),
      by_category: [...byCategory]
        .sort((a, b) => b[1] - a[1])
        .map(([category, amount]) => ({ category, amount: fromMinor(amount, currency) })),
      by_month: [...byMonth]
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([month, amount]) => ({ month, amount: fromMinor(amount, currency) })),
      by_day: [...byDay]
        .sort(([a], [b]) => a.localeCompare(b))
        .map(([date, amount]) => ({ date, amount: fromMinor(amount, currency) })),
      count,
    };
  }
}
