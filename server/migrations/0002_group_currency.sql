-- One currency per group. Every expense is also kept in its group's currency
-- (`group_amount`, integer minor units of the group's default_currency), so
-- balances and settle-up add up across currencies. `rate` is what one unit of
-- the expense's currency was worth in the group's currency, as a decimal
-- string; NULL when the expense is in the group's currency. `rate_custom` is 1
-- when someone typed the rate (their card's, say) instead of taking the
-- market rate of the expense's date.
ALTER TABLE expenses ADD COLUMN rate TEXT;
ALTER TABLE expenses ADD COLUMN rate_custom INTEGER NOT NULL DEFAULT 0;
ALTER TABLE expenses ADD COLUMN group_amount INTEGER;
ALTER TABLE expense_payers ADD COLUMN group_amount INTEGER;
ALTER TABLE expense_splits ADD COLUMN group_amount INTEGER;

-- Expenses already in their group's currency need no rate. The others are
-- converted at their date's rate the next time someone reads the group.
UPDATE expenses SET group_amount = amount
  WHERE currency = (SELECT g.default_currency FROM groups g WHERE g.id = expenses.group_id);
UPDATE expense_payers SET group_amount = amount
  WHERE expense_id IN (SELECT id FROM expenses WHERE group_amount IS NOT NULL);
UPDATE expense_splits SET group_amount = amount
  WHERE expense_id IN (SELECT id FROM expenses WHERE group_amount IS NOT NULL);
CREATE INDEX expenses_unconverted ON expenses (group_id) WHERE group_amount IS NULL;

-- Market rates, one row per day: units of each currency per US dollar, as a
-- JSON object keyed by currency code.
CREATE TABLE fx_rates (
  date TEXT PRIMARY KEY,
  per_usd TEXT NOT NULL,
  fetched_at TEXT NOT NULL
);
