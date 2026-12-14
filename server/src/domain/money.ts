/**
 * Money is stored as integer minor units and travels as decimal strings, so no
 * amount ever passes through a float. Every split is computed in minor units
 * and its leftover units are handed out in line order, so lines always sum to
 * the total exactly.
 */
import { ApiError } from "./errors.js";

/** Currencies people use without fractional units. Everything else has two decimals. */
const ZERO_DECIMAL = new Set(["TWD", "JPY", "KRW", "VND", "IDR", "CLP", "ISK", "HUF"]);

/** Largest amount we accept, in minor units: far below Number.MAX_SAFE_INTEGER. */
const MAX_MINOR = 1_000_000_000_000;

export function exponent(currency: string): number {
  return ZERO_DECIMAL.has(currency) ? 0 : 2;
}

export function normalizeCurrency(value: unknown): string {
  const code = String(value ?? "").trim().toUpperCase();
  if (!/^[A-Z]{3}$/.test(code)) {
    throw new ApiError(400, "invalid_currency", `"${String(value)}" is not a three-letter currency code.`);
  }
  return code;
}

/**
 * Parse a decimal amount ("1280", "12.5", 12.5) into minor units of `currency`.
 * Rejects more fractional digits than the currency has, and signs unless allowed.
 */
export function toMinor(value: unknown, currency: string, options: { allowZero?: boolean; field?: string } = {}): number {
  const field = options.field ?? "amount";
  const text = typeof value === "number" ? numberToPlain(value) : String(value ?? "").trim().replace(/[,\s_]/g, "");
  const match = /^(\d+)(?:\.(\d+))?$/.exec(text);
  if (!match) {
    throw new ApiError(400, "invalid_amount", `${field} must be a positive decimal number, got "${String(value)}".`);
  }
  const digits = exponent(currency);
  const fraction = (match[2] ?? "").replace(/0+$/, "");
  if (fraction.length > digits) {
    throw new ApiError(
      400,
      "invalid_amount",
      digits === 0
        ? `${currency} amounts have no decimals (${field} "${text}").`
        : `${currency} amounts have at most ${digits} decimals (${field} "${text}").`
    );
  }
  const minor = Number(match[1] + fraction.padEnd(digits, "0"));
  if (!Number.isSafeInteger(minor) || minor > MAX_MINOR) {
    throw new ApiError(400, "invalid_amount", `${field} is too large.`);
  }
  if (minor === 0 && !options.allowZero) {
    throw new ApiError(400, "invalid_amount", `${field} must be greater than zero.`);
  }
  return minor;
}

/** Minor units to a plain decimal string with the currency's decimals ("-12.50", "1280"). */
export function fromMinor(minor: number, currency: string): string {
  const digits = exponent(currency);
  const sign = minor < 0 ? "-" : "";
  const abs = Math.abs(minor);
  if (digits === 0) return `${sign}${abs}`;
  const scale = 10 ** digits;
  const whole = Math.floor(abs / scale);
  const fraction = String(abs % scale).padStart(digits, "0");
  return `${sign}${whole}.${fraction}`;
}

/** Symbols the app also shows; other currencies use their code. */
const SYMBOLS: Record<string, string> = {
  TWD: "NT$", JPY: "¥", USD: "$", EUR: "€", GBP: "£", CNY: "CN¥", HKD: "HK$", KRW: "₩",
  SGD: "S$", AUD: "A$", CAD: "CA$", THB: "฿", VND: "₫",
};

/** A display string for summaries: "NT$1,280", "$12.50", "CHF 9.90". */
export function display(minor: number, currency: string): string {
  const [whole, fraction] = fromMinor(Math.abs(minor), currency).split(".");
  const grouped = whole.replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  const prefix = SYMBOLS[currency] ?? `${currency} `;
  return `${minor < 0 ? "-" : ""}${prefix}${grouped}${fraction ? `.${fraction}` : ""}`;
}

/**
 * Parse an exchange rate typed by a person or agent: a positive decimal with
 * at most 12 decimals. Returns it normalized ("4.50" → "4.5").
 */
export function parseRate(value: unknown): string {
  const text = typeof value === "number" ? numberToPlain(value) : String(value ?? "").trim().replace(/[,\s_]/g, "");
  const match = /^(\d+)(?:\.(\d+))?$/.exec(text);
  const fraction = (match?.[2] ?? "").replace(/0+$/, "");
  const whole = (match?.[1] ?? "").replace(/^0+(?=\d)/, "");
  if (!match || fraction.length > 12 || whole.length > 12 || /^0*$/.test(whole + fraction)) {
    throw new ApiError(400, "invalid_rate", `rate must be a positive decimal number, got "${String(value)}".`);
  }
  return fraction ? `${whole}.${fraction}` : whole;
}

/**
 * Convert minor units of `from` into minor units of `to` at `rate` (units of
 * `to` per unit of `from`, a decimal string), rounding half away from zero.
 */
export function convert(minor: number, from: string, to: string, rate: string): number {
  const [whole, fraction = ""] = rate.split(".");
  const num = BigInt(Math.abs(minor)) * BigInt(whole + fraction) * 10n ** BigInt(exponent(to));
  const den = 10n ** BigInt(fraction.length + exponent(from));
  const result = Number((2n * num + den) / (2n * den));
  if (result > MAX_MINOR) throw new ApiError(400, "invalid_amount", "The amount is too large after conversion.");
  return minor < 0 ? -result : result;
}

/**
 * An expense in its group's currency: the total converted at `rate` (null when
 * the currencies match), then shared out over payers and split lines in
 * proportion to their own amounts, so both sides still add up to one total.
 */
export function toGroupCurrency(
  total: number,
  payers: number[],
  splits: number[],
  from: string,
  to: string,
  rate: string | null
): { total: number; payers: number[]; splits: number[] } {
  if (rate === null) return { total, payers, splits };
  const converted = convert(total, from, to, rate);
  const share = (amounts: number[]) =>
    converted === 0 ? amounts.map(() => 0) : apportion(converted, amounts.map((a) => BigInt(a)));
  return { total: converted, payers: share(payers), splits: share(splits) };
}

function numberToPlain(value: number): string {
  if (!Number.isFinite(value)) return String(value);
  // Avoid exponent notation; 12 significant fractional digits is plenty for money input.
  return value.toFixed(12).replace(/\.?0+$/, "");
}

/** Parse a positive decimal weight or percentage into an exact rational (numerator / 10^scale). */
function parseDecimal(value: unknown, field: string): { units: bigint; scale: number } {
  const text = typeof value === "number" ? numberToPlain(value) : String(value ?? "").trim();
  const match = /^(\d+)(?:\.(\d+))?$/.exec(text);
  if (!match) throw new ApiError(400, "invalid_split", `${field} must be a non-negative number, got "${String(value)}".`);
  const fraction = (match[2] ?? "").slice(0, 12);
  return { units: BigInt(match[1] + fraction), scale: fraction.length };
}

/**
 * Distribute `total` minor units proportionally to `weights` (non-negative
 * bigints on a common scale). Largest-remainder would be fairer, but
 * line-order distribution of leftovers is predictable for people reading the
 * result and matches what the app previews.
 */
export function apportion(total: number, weights: bigint[]): number[] {
  const sum = weights.reduce((a, b) => a + b, 0n);
  if (sum === 0n) throw new ApiError(400, "invalid_split", "Split weights must not all be zero.");
  const big = BigInt(total);
  const shares = weights.map((w) => (big * w) / sum);
  let left = total - shares.reduce((a, b) => a + Number(b), 0);
  const result = shares.map(Number);
  for (let i = 0; left > 0 && i < result.length * 2; i += 1) {
    const index = i % result.length;
    if (weights[index] === 0n) continue;
    result[index] += 1;
    left -= 1;
  }
  return result;
}

export type SplitMethod = "equal" | "exact" | "percent" | "shares";

export interface SplitLineInput {
  member_id: string;
  value?: unknown;
}

export interface ResolvedLine {
  member_id: string;
  /** The method-specific input, normalized, or null for equal splits. */
  value: string | null;
  amount: number;
}

/** Resolve split lines into minor-unit amounts that add up to `total`. */
export function resolveSplit(total: number, currency: string, method: SplitMethod, lines: SplitLineInput[]): ResolvedLine[] {
  if (lines.length === 0) throw new ApiError(400, "invalid_split", "A split needs at least one person.");
  const seen = new Set<string>();
  for (const line of lines) {
    if (seen.has(line.member_id)) throw new ApiError(400, "invalid_split", "Each person may appear once in a split.");
    seen.add(line.member_id);
  }
  switch (method) {
    case "equal": {
      const amounts = apportion(total, lines.map(() => 1n));
      return lines.map((line, i) => ({ member_id: line.member_id, value: null, amount: amounts[i] }));
    }
    case "exact": {
      const amounts = lines.map((line) => toMinor(line.value, currency, { allowZero: true, field: "split amount" }));
      const sum = amounts.reduce((a, b) => a + b, 0);
      if (sum !== total) {
        throw new ApiError(
          400,
          "split_mismatch",
          `Split amounts add up to ${fromMinor(sum, currency)}, but the total is ${fromMinor(total, currency)}.`
        );
      }
      return lines.map((line, i) => ({ member_id: line.member_id, value: fromMinor(amounts[i], currency), amount: amounts[i] }));
    }
    case "percent":
    case "shares": {
      const parsed = lines.map((line) => parseDecimal(line.value, method === "percent" ? "percent" : "shares"));
      const scale = Math.max(...parsed.map((p) => p.scale));
      const weights = parsed.map((p) => p.units * 10n ** BigInt(scale - p.scale));
      if (method === "percent") {
        const hundred = 100n * 10n ** BigInt(scale);
        const sum = weights.reduce((a, b) => a + b, 0n);
        if (sum !== hundred) {
          throw new ApiError(400, "split_mismatch", `Percentages must add up to 100, got ${formatScaled(sum, scale)}.`);
        }
      }
      const amounts = apportion(total, weights);
      return lines.map((line, i) => ({
        member_id: line.member_id,
        value: formatScaled(weights[i], scale),
        amount: amounts[i],
      }));
    }
    default:
      throw new ApiError(400, "invalid_split", `Unknown split method "${String(method)}".`);
  }
}

function formatScaled(units: bigint, scale: number): string {
  if (scale === 0) return units.toString();
  const text = units.toString().padStart(scale + 1, "0");
  const whole = text.slice(0, text.length - scale);
  const fraction = text.slice(text.length - scale).replace(/0+$/, "");
  return fraction ? `${whole}.${fraction}` : whole;
}

export interface PayerInput {
  member_id: string;
  amount?: unknown;
}

/** Resolve payers; a single payer may omit the amount and pays the total. */
export function resolvePayers(total: number, currency: string, payers: PayerInput[]): { member_id: string; amount: number }[] {
  if (payers.length === 0) throw new ApiError(400, "invalid_payers", "Someone has to pay.");
  if (payers.length === 1 && (payers[0].amount === undefined || payers[0].amount === null || payers[0].amount === "")) {
    return [{ member_id: payers[0].member_id, amount: total }];
  }
  const seen = new Set<string>();
  const resolved = payers.map((payer) => {
    if (seen.has(payer.member_id)) throw new ApiError(400, "invalid_payers", "Each payer may appear once.");
    seen.add(payer.member_id);
    return { member_id: payer.member_id, amount: toMinor(payer.amount, currency, { field: "paid amount" }) };
  });
  const sum = resolved.reduce((a, b) => a + b.amount, 0);
  if (sum !== total) {
    throw new ApiError(
      400,
      "payers_mismatch",
      `Paid amounts add up to ${fromMinor(sum, currency)}, but the total is ${fromMinor(total, currency)}.`
    );
  }
  return resolved;
}
