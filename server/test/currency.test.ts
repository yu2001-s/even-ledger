import { describe, expect, it } from "vitest";
import { Rates, rateString } from "../src/domain/fx.js";
import { convert, parseRate, toGroupCurrency } from "../src/domain/money.js";

describe("parseRate / convert", () => {
  it("normalizes typed rates and rejects junk", () => {
    expect(parseRate("4.50")).toBe("4.5");
    expect(parseRate(0.2063)).toBe("0.2063");
    expect(parseRate("007")).toBe("7");
    expect(() => parseRate("0")).toThrow(/positive/);
    expect(() => parseRate("-1")).toThrow(/positive/);
    expect(() => parseRate("abc")).toThrow(/positive/);
    expect(() => parseRate("1.0000000000001")).toThrow(/positive/);
  });

  it("converts between currencies with different decimals, rounding half up", () => {
    expect(convert(4200, "JPY", "TWD", "0.2063")).toBe(866); // 866.46
    expect(convert(1250, "USD", "TWD", "32.1")).toBe(401); // 401.25
    expect(convert(1000, "TWD", "USD", "0.031")).toBe(3100); // $31.00
    expect(convert(5, "TWD", "TWD", "0.5")).toBe(3); // 2.5 → 3
    expect(convert(-5, "TWD", "TWD", "0.5")).toBe(-3);
  });

  it("keeps payers and splits adding up to the converted total", () => {
    const g = toGroupCurrency(1000, [1000], [334, 333, 333], "CNY", "TWD", "4.4712");
    expect(g.total).toBe(convert(1000, "CNY", "TWD", "4.4712"));
    expect(g.payers).toEqual([g.total]);
    expect(g.splits.reduce((a, b) => a + b, 0)).toBe(g.total);
    expect(toGroupCurrency(900, [900], [450, 450], "TWD", "TWD", null)).toEqual({ total: 900, payers: [900], splits: [450, 450] });
  });
});

describe("rateString", () => {
  it("writes 8 significant digits without exponents", () => {
    expect(rateString(4.47123456789)).toBe("4.4712346");
    expect(rateString(32.1)).toBe("32.1");
    expect(rateString(0.0063199642)).toBe("0.0063199642");
    expect(rateString(0.0000000123456789)).toBe("0.000000012345679");
    expect(rateString(158130000)).toBe("158130000");
  });
});

/** Just enough of D1 for the fx_rates cache. */
function fakeDb(store = new Map<string, string>()) {
  return {
    store,
    prepare(sql: string) {
      return {
        bind(...args: unknown[]) {
          return {
            async first() {
              const value = store.get(String(args[0]));
              return value ? { per_usd: value } : null;
            },
            async all() {
              const dates = JSON.parse(String(args[0])) as string[];
              return { results: dates.filter((d) => store.has(d)).map((date) => ({ date, per_usd: store.get(date)! })) };
            },
            async run() {
              if (sql.startsWith("INSERT")) store.set(String(args[0]), String(args[1]));
              return {};
            },
          };
        },
      };
    },
  };
}

function fakeFetch(days: Record<string, Record<string, number>>, calls: string[] = []): typeof fetch {
  return async (input) => {
    const url = String(input);
    calls.push(url);
    const day = /currency-api@([\w-]+)\//.exec(url)?.[1] ?? /\/\/([\w-]+)\.currency-api/.exec(url)?.[1] ?? "";
    const date = day === "latest" ? Object.keys(days).sort().at(-1)! : day;
    if (!days[date]) return new Response("Not found", { status: 404 });
    return Response.json({ date, usd: days[date] });
  };
}

describe("Rates", () => {
  const days = {
    "2026-10-20": { twd: 32, jpy: 160, usd: 1, "1inch": 10 },
    "2026-10-24": { twd: 30, jpy: 150, usd: 1 },
  };

  it("crosses through the dollar, caches a day once, and borrows the latest for unpublished days", async () => {
    const calls: string[] = [];
    const db = fakeDb();
    const rates = new Rates(db as unknown as D1Database, fakeFetch(days, calls));
    expect(await rates.rate("JPY", "TWD", "2026-10-20")).toBe("0.2");
    expect(await rates.rate("TWD", "JPY", "2026-10-20")).toBe("5");
    expect(calls).toHaveLength(1);
    expect(JSON.parse(db.store.get("2026-10-20")!)).toEqual({ TWD: 32, JPY: 160, USD: 1 });

    expect(await rates.rate("JPY", "TWD", "2026-10-25")).toBe("0.2");
    expect(db.store.has("2026-10-25")).toBe(false);

    const again = new Rates(db as unknown as D1Database, fakeFetch(days, calls));
    const before = calls.length;
    await again.prefetch(["2026-10-20", "2026-10-20"]);
    expect(await again.rate("USD", "TWD", "2026-10-20")).toBe("32");
    expect(calls.length).toBe(before);
  });

  it("refuses currencies the market table doesn't have", async () => {
    const rates = new Rates(fakeDb() as unknown as D1Database, fakeFetch(days));
    await expect(rates.rate("XYZ", "TWD", "2026-10-20")).rejects.toThrow(/no market rate for XYZ/);
  });

  it("says so when the source is unreachable", async () => {
    const broken: typeof fetch = async () => {
      throw new Error("offline");
    };
    const rates = new Rates(fakeDb() as unknown as D1Database, broken);
    await expect(rates.rate("JPY", "TWD", "2026-10-20")).rejects.toThrow(/Couldn't get exchange rates/);
  });
});
