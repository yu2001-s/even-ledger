/**
 * Who should pay whom. Balances come in one currency, the group's: expenses in
 * other currencies were converted when they were recorded.
 */

export interface Transfer {
  from: string;
  to: string;
  currency: string;
  amount: number;
}

/**
 * Fewest-ish transfers that zero every balance: repeatedly match the largest
 * debtor with the largest creditor. `balances` maps member → net minor units
 * (positive is owed money) for one currency.
 */
export function simplify(balances: Map<string, number>, currency: string): Transfer[] {
  const debtors = [...balances].filter(([, v]) => v < 0).map(([id, v]) => ({ id, left: -v }));
  const creditors = [...balances].filter(([, v]) => v > 0).map(([id, v]) => ({ id, left: v }));
  const transfers: Transfer[] = [];
  const byLeft = (a: { id: string; left: number }, b: { id: string; left: number }) =>
    b.left - a.left || a.id.localeCompare(b.id);
  while (debtors.length && creditors.length) {
    debtors.sort(byLeft);
    creditors.sort(byLeft);
    const debtor = debtors[0];
    const creditor = creditors[0];
    const amount = Math.min(debtor.left, creditor.left);
    transfers.push({ from: debtor.id, to: creditor.id, currency, amount });
    debtor.left -= amount;
    creditor.left -= amount;
    if (debtor.left === 0) debtors.shift();
    if (creditor.left === 0) creditors.shift();
  }
  return transfers;
}

export interface LedgerEntry {
  currency: string;
  payers: { member_id: string; amount: number }[];
  splits: { member_id: string; amount: number }[];
}

/**
 * Debts exactly as recorded, without simplifying across people: on each
 * expense, everyone owes the payers in proportion to what each paid. Opposite
 * debts between the same two people cancel.
 */
export function pairwise(entries: LedgerEntry[]): Transfer[] {
  const owed = new Map<string, number>(); // `${currency}\n${from}\n${to}` → minor units
  for (const entry of entries) {
    const total = entry.payers.reduce((a, p) => a + p.amount, 0);
    if (total === 0) continue;
    for (const split of entry.splits) {
      let left = split.amount;
      entry.payers.forEach((payer, index) => {
        const last = index === entry.payers.length - 1;
        const part = last ? left : Math.floor((split.amount * payer.amount) / total);
        left -= part;
        if (part === 0 || payer.member_id === split.member_id) return;
        const key = `${entry.currency}\n${split.member_id}\n${payer.member_id}`;
        owed.set(key, (owed.get(key) ?? 0) + part);
      });
    }
  }
  const transfers: Transfer[] = [];
  const done = new Set<string>();
  for (const [key, amount] of owed) {
    if (done.has(key)) continue;
    const [currency, from, to] = key.split("\n");
    const reverseKey = `${currency}\n${to}\n${from}`;
    done.add(key);
    done.add(reverseKey);
    const net = amount - (owed.get(reverseKey) ?? 0);
    if (net > 0) transfers.push({ from, to, currency, amount: net });
    else if (net < 0) transfers.push({ from: to, to: from, currency, amount: -net });
  }
  return transfers.sort((a, b) => a.currency.localeCompare(b.currency) || b.amount - a.amount);
}
