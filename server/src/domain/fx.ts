/**
 * Market exchange rates, for putting expenses into their group's currency and
 * spending stats into the reader's. One table per day (units of every
 * currency per US dollar) from fawazahmed0/exchange-api: free, daily, and
 * unlike ECB-based sources it has TWD. Tables are cached in D1, so each day is
 * fetched once. Rates leave this module as decimal strings, like amounts.
 */
import { ApiError } from "./errors.js";

type Table = Map<string, number>;

const SOURCES = [
  (day: string) => `https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@${day}/v1/currencies/usd.min.json`,
  (day: string) => `https://${day}.currency-api.pages.dev/v1/currencies/usd.min.json`,
];

/** A market rate as a plain decimal with 8 significant digits ("4.4712345", "0.0063199642"). */
export function rateString(value: number): string {
  if (!Number.isFinite(value) || value <= 0) throw new Error(`Not a rate: ${value}`);
  const [mantissa, exp] = value.toExponential(7).split("e");
  const digits = mantissa.replace(".", "");
  const e = Number(exp);
  const text =
    e >= 7 ? digits + "0".repeat(e - 7) : e >= 0 ? `${digits.slice(0, e + 1)}.${digits.slice(e + 1)}` : `0.${"0".repeat(-e - 1)}${digits}`;
  return text.includes(".") ? text.replace(/\.?0+$/, "") : text;
}

export class Rates {
  private readonly tables = new Map<string, Promise<Table>>();

  constructor(
    private readonly db: D1Database,
    private readonly fetcher: typeof fetch = (input, init) => fetch(input, init)
  ) {}

  /** Units of `to` per unit of `from` on `date`. */
  async rate(from: string, to: string, date: string): Promise<string> {
    if (from === to) return "1";
    return cross(await this.table(date), from, to);
  }

  /** Load the tables for many days at once: cached ones in one query, the rest a few fetches at a time. */
  async prefetch(dates: Iterable<string>): Promise<void> {
    const missing = [...new Set(dates)].filter((d) => !this.tables.has(d));
    if (missing.length === 0) return;
    const { results } = await this.db
      .prepare("SELECT date, per_usd FROM fx_rates WHERE date IN (SELECT value FROM json_each(?))")
      .bind(JSON.stringify(missing))
      .all<{ date: string; per_usd: string }>();
    for (const row of results) this.tables.set(row.date, Promise.resolve(parseTable(JSON.parse(row.per_usd))));
    const queue = missing.filter((d) => !this.tables.has(d));
    const worker = async () => {
      for (let day = queue.shift(); day; day = queue.shift()) await this.remember(day, this.fetchDay(day));
    };
    await Promise.all(Array.from({ length: Math.min(6, queue.length) }, worker));
  }

  /** The day's table: cached, else fetched. */
  table(date: string): Promise<Table> {
    return this.tables.get(date) ?? this.remember(date, this.load(date));
  }

  private remember(date: string, table: Promise<Table>): Promise<Table> {
    this.tables.set(date, table);
    table.catch(() => this.tables.delete(date));
    return table;
  }

  private async load(date: string): Promise<Table> {
    const row = await this.db.prepare("SELECT per_usd FROM fx_rates WHERE date = ?").bind(date).first<{ per_usd: string }>();
    return row ? parseTable(JSON.parse(row.per_usd)) : this.fetchDay(date);
  }

  /**
   * Fetch a day and cache it. Days the source doesn't have (today before it's
   * published, the future, before its history starts) use the latest table,
   * uncached, so a day gets its own rates once they exist.
   */
  private async fetchDay(date: string): Promise<Table> {
    const day = (await this.download(date)) ?? (await this.download("latest"));
    if (!day) throw new ApiError(503, "rate_unavailable", "Couldn't get exchange rates. Enter the rate yourself.");
    if (day.date === date) {
      await this.db
        .prepare("INSERT OR REPLACE INTO fx_rates (date, per_usd, fetched_at) VALUES (?, ?, ?)")
        .bind(date, JSON.stringify(Object.fromEntries(day.table)), new Date().toISOString())
        .run();
    }
    return day.table;
  }

  /** The day's table, or null when every source says it doesn't exist. Network trouble throws. */
  private async download(day: string): Promise<{ date: string; table: Table } | null> {
    let failed = false;
    for (const source of SOURCES) {
      try {
        const response = await this.fetcher(source(day), { signal: AbortSignal.timeout(5000) });
        if (response.status === 404) continue;
        if (!response.ok) throw new Error(`HTTP ${response.status}`);
        const body = (await response.json()) as { date?: string; usd?: Record<string, unknown> };
        const table = parseTable(body.usd ?? {});
        if (typeof body.date !== "string" || table.size === 0) throw new Error("Malformed rate table");
        return { date: body.date, table };
      } catch {
        failed = true;
      }
    }
    if (failed) {
      throw new ApiError(503, "rate_unavailable", "Couldn't get exchange rates right now. Try again, or enter the rate yourself.");
    }
    return null;
  }
}

function parseTable(raw: Record<string, unknown>): Table {
  const table: Table = new Map();
  for (const [code, value] of Object.entries(raw)) {
    if (/^[a-z]{3}$/i.test(code) && typeof value === "number" && Number.isFinite(value) && value > 0) {
      table.set(code.toUpperCase(), value);
    }
  }
  return table;
}

function cross(table: Table, from: string, to: string): string {
  const fromPerUsd = table.get(from);
  const toPerUsd = table.get(to);
  const unknown = fromPerUsd === undefined ? from : toPerUsd === undefined ? to : null;
  if (unknown) {
    throw new ApiError(400, "rate_unavailable", `There's no market rate for ${unknown}. Enter the rate yourself.`);
  }
  return rateString(toPerUsd! / fromPerUsd!);
}
