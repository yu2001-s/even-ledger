import { describe, expect, it } from "vitest";
import { apportion, display, fromMinor, resolvePayers, resolveSplit, toMinor } from "../src/domain/money.js";
import { pairwise, simplify } from "../src/domain/settle.js";

describe("toMinor / fromMinor", () => {
  it("uses no decimals for TWD and two for USD", () => {
    expect(toMinor("1280", "TWD")).toBe(1280);
    expect(toMinor("12.5", "USD")).toBe(1250);
    expect(toMinor(12.5, "USD")).toBe(1250);
    expect(toMinor("1,280", "TWD")).toBe(1280);
    expect(fromMinor(1250, "USD")).toBe("12.50");
    expect(fromMinor(-5, "USD")).toBe("-0.05");
    expect(fromMinor(-350, "TWD")).toBe("-350");
  });

  it("rejects too many decimals, signs, zero and junk", () => {
    expect(() => toMinor("100.4", "TWD")).toThrow(/no decimals/);
    expect(() => toMinor("1.005", "USD")).toThrow(/at most 2/);
    expect(() => toMinor("-3", "USD")).toThrow();
    expect(() => toMinor("0", "USD")).toThrow(/greater than zero/);
    expect(toMinor("0", "USD", { allowZero: true })).toBe(0);
    expect(() => toMinor("abc", "USD")).toThrow();
    expect(toMinor("100.00", "TWD")).toBe(100);
  });

  it("formats for display", () => {
    expect(display(128000, "TWD")).toBe("NT$128,000");
    expect(display(-123456, "USD")).toBe("-$1,234.56");
    expect(display(990, "CHF")).toBe("CHF 9.90");
  });
});

describe("splits", () => {
  it("splits equally and gives leftovers to the first lines", () => {
    const lines = resolveSplit(1000, "TWD", "equal", [{ member_id: "a" }, { member_id: "b" }, { member_id: "c" }]);
    expect(lines.map((l) => l.amount)).toEqual([334, 333, 333]);
  });

  it("checks exact splits add up", () => {
    expect(
      resolveSplit(1000, "TWD", "exact", [
        { member_id: "a", value: "500" },
        { member_id: "b", value: 300 },
        { member_id: "c", value: "200" },
      ]).map((l) => l.amount)
    ).toEqual([500, 300, 200]);
    expect(() =>
      resolveSplit(1000, "TWD", "exact", [
        { member_id: "a", value: "500" },
        { member_id: "b", value: "300" },
      ])
    ).toThrow(/add up to 800/);
  });

  it("splits by percent and shares", () => {
    const percent = resolveSplit(1000, "TWD", "percent", [
      { member_id: "a", value: "50" },
      { member_id: "b", value: "25" },
      { member_id: "c", value: 25 },
    ]);
    expect(percent.map((l) => l.amount)).toEqual([500, 250, 250]);
    expect(() =>
      resolveSplit(1000, "TWD", "percent", [
        { member_id: "a", value: "50" },
        { member_id: "b", value: "40" },
      ])
    ).toThrow(/100/);
    const thirds = resolveSplit(10000, "USD", "percent", [
      { member_id: "a", value: "33.33" },
      { member_id: "b", value: "33.33" },
      { member_id: "c", value: "33.34" },
    ]);
    expect(thirds.reduce((a, l) => a + l.amount, 0)).toBe(10000);
    const shares = resolveSplit(1001, "TWD", "shares", [
      { member_id: "a", value: "2" },
      { member_id: "b", value: "1" },
      { member_id: "c", value: "1.5" },
    ]);
    expect(shares.reduce((a, l) => a + l.amount, 0)).toBe(1001);
    expect(shares.map((l) => l.value)).toEqual(["2", "1", "1.5"]);
  });

  it("never gives leftovers to zero-weight lines", () => {
    expect(apportion(5, [1n, 0n, 1n])).toEqual([3, 0, 2]);
  });

  it("rejects duplicate people", () => {
    expect(() => resolveSplit(100, "TWD", "equal", [{ member_id: "a" }, { member_id: "a" }])).toThrow();
  });
});

describe("payers", () => {
  it("lets one payer omit the amount", () => {
    expect(resolvePayers(500, "TWD", [{ member_id: "a" }])).toEqual([{ member_id: "a", amount: 500 }]);
  });
  it("checks several payers add up", () => {
    expect(() => resolvePayers(500, "TWD", [{ member_id: "a", amount: "100" }, { member_id: "b", amount: "100" }])).toThrow(
      /add up to 200/
    );
  });
});

describe("settlements", () => {
  it("simplifies to few transfers", () => {
    const transfers = simplify(
      new Map([
        ["a", 300],
        ["b", -100],
        ["c", -200],
      ]),
      "TWD"
    );
    expect(transfers).toEqual([
      { from: "c", to: "a", currency: "TWD", amount: 200 },
      { from: "b", to: "a", currency: "TWD", amount: 100 },
    ]);
  });

  it("keeps pairwise debts and cancels opposite ones", () => {
    const transfers = pairwise([
      {
        currency: "TWD",
        payers: [{ member_id: "a", amount: 900 }],
        splits: [
          { member_id: "a", amount: 300 },
          { member_id: "b", amount: 300 },
          { member_id: "c", amount: 300 },
        ],
      },
      {
        currency: "TWD",
        payers: [{ member_id: "b", amount: 100 }],
        splits: [{ member_id: "a", amount: 100 }],
      },
    ]);
    expect(transfers).toEqual([
      { from: "c", to: "a", currency: "TWD", amount: 300 },
      { from: "b", to: "a", currency: "TWD", amount: 200 },
    ]);
  });
});
