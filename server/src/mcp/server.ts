/**
 * The agent connector. Every tool calls the same Ledger the app uses, as the
 * person who approved the agent, with writes attributed to the agent. Tools
 * take names where people would ("me", "Mom", "Japan trip") and answer with
 * names next to IDs so an agent can talk about the result without lookups.
 */
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { z } from "zod";
import type { Actor, Env } from "../env.js";
import { ApiError } from "../domain/errors.js";
import { fromMinor, toMinor } from "../domain/money.js";
import {
  CATEGORIES,
  Ledger,
  type ExpenseInput,
  type ExpenseView,
  type GroupSummaryView,
  type GroupView,
  type MemberView,
} from "../domain/ledger.js";

const VERSION = "0.1.0";

const INSTRUCTIONS = `Even is the user's shared ledger for bookkeeping (記帳) and splitting bills (分帳) with family and friends. You act as the user; everything you add shows up in their app and their groups' activity as written by you on their behalf.

- Groups: "personal" is the user's own ledger for their own spending. Other groups are shared with people. Refer to a group by ID or by name.
- Members: refer to people by member ID, by name, or "me" for the user. Call get_group first to see who is in a shared group.
- Amounts are decimal strings or numbers in the expense currency. TWD and JPY have no decimals.
- Each group has one currency (default_currency); balances and settle-up are in it. An expense in another currency is converted at the market rate of its date, or at \`rate\` when the user knows what they actually paid (e.g. their card's rate): units of the group currency per 1 unit of the expense currency.
- add_expense defaults: the group's currency, today's date (Asia/Taipei), the user paid, split equally among everyone in the group. For personal spending use group "personal".
- Settling up is record_payment (who paid whom), not an expense.
- add_expense, update_expense, delete_expense and record_payment answer with the group's balances after the change: report those. Don't call get_group or get_balances in parallel with a write; a read sent alongside it can finish first and show the balances from before.
- Don't guess amounts, payers or who shared a cost; ask the user when unclear. Confirm before deleting.`;

const amount = z.union([z.string(), z.number()]).describe('A positive decimal amount, e.g. "1280" or "12.50".');
const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).describe("Calendar date, YYYY-MM-DD.");
const groupRef = z.string().describe('Group ID, group name, or "personal" for the user\'s own ledger.');
const category = z.enum(CATEGORIES).describe("Spending category.");
const rate = z
  .union([z.string(), z.number()])
  .describe(
    'Exchange rate when the currency differs from the group\'s: group-currency units per 1 unit of the expense currency, e.g. "4.47" for CNY in a TWD group. Omit to use the market rate of the date.'
  );

const payersSchema = z
  .union([
    z.string().describe('One payer who paid the whole amount: member ID, name, or "me".'),
    z.array(z.object({ member: z.string(), amount })).describe("Several payers with how much each paid; must add up to the total."),
  ])
  .describe('Who paid. Defaults to "me".');

const splitSchema = z
  .object({
    method: z
      .enum(["equal", "exact", "percent", "shares"])
      .default("equal")
      .describe("equal: same share each. exact: amounts. percent: must total 100. shares: weights like 2/1/1."),
    among: z
      .array(z.string())
      .optional()
      .describe("For equal splits: the people sharing it. Defaults to everyone in the group."),
    lines: z
      .array(z.object({ member: z.string(), value: amount }))
      .optional()
      .describe("For exact, percent or shares: each person with their amount, percentage or weight."),
  })
  .describe("How the cost is shared. Defaults to an equal split among everyone in the group.");

type ToolResult = { content: { type: "text"; text: string }[]; isError?: boolean };

function ok(value: unknown): ToolResult {
  return { content: [{ type: "text", text: JSON.stringify(value, null, 1) }] };
}

async function run(fn: () => Promise<unknown>): Promise<ToolResult> {
  try {
    return ok(await fn());
  } catch (error) {
    if (error instanceof ApiError) {
      return { content: [{ type: "text", text: `Error (${error.code}): ${error.message}` }], isError: true };
    }
    throw error;
  }
}

function norm(value: string): string {
  return value.trim().toLowerCase().normalize("NFKC");
}

class Resolver {
  constructor(private readonly ledger: Ledger) {}

  async group(ref: string): Promise<GroupView> {
    const groups = await this.ledger.listGroups();
    const found = this.pickGroup(groups, ref);
    return this.ledger.getGroup(found.id);
  }

  private pickGroup(groups: GroupSummaryView[], ref: string): GroupSummaryView {
    const key = norm(ref);
    if (["personal", "me", "mine", "my ledger", "個人", "个人"].includes(key)) {
      const personal = groups.find((g) => g.kind === "personal");
      if (personal) return personal;
    }
    const exact = groups.find((g) => g.id === ref) ?? groups.find((g) => norm(g.name) === key);
    if (exact) return exact;
    const partial = groups.filter((g) => norm(g.name).includes(key));
    if (partial.length === 1) return partial[0];
    const names = groups.map((g) => (g.kind === "personal" ? '"personal"' : `"${g.name}"`)).join(", ");
    throw new ApiError(
      404,
      partial.length > 1 ? "ambiguous_group" : "unknown_group",
      partial.length > 1 ? `"${ref}" matches several groups. Use one of: ${names}.` : `No group "${ref}". Groups: ${names}.`
    );
  }

  member(group: GroupView, ref: string, options: { activeOnly?: boolean } = {}): MemberView {
    const members = options.activeOnly ? group.members.filter((m) => m.active) : group.members;
    const key = norm(ref);
    if (["me", "i", "myself", "我"].includes(key)) {
      const me = group.members.find((m) => m.is_me);
      if (me) return me;
    }
    const exact = members.find((m) => m.id === ref) ?? members.find((m) => norm(m.name) === key);
    if (exact) return exact;
    const partial = members.filter((m) => norm(m.name).startsWith(key) || norm(m.name).includes(key));
    if (partial.length === 1) return partial[0];
    const names = members.map((m) => `"${m.name}"${m.is_me ? " (me)" : ""}`).join(", ");
    throw new ApiError(
      404,
      partial.length > 1 ? "ambiguous_member" : "unknown_member",
      partial.length > 1
        ? `"${ref}" matches several people in ${group.name}. Use one of: ${names}.`
        : `No one called "${ref}" in ${group.name}. Members: ${names}. Use add_member to add someone.`
    );
  }
}

function names(group: GroupView): Map<string, string> {
  return new Map(group.members.map((m) => [m.id, m.is_me ? `${m.name} (me)` : m.name]));
}

function describeGroup(group: GroupView) {
  const who = names(group);
  return {
    id: group.id,
    name: group.kind === "personal" ? "personal" : group.name,
    kind: group.kind,
    emoji: group.emoji,
    default_currency: group.default_currency,
    simplify_debts: group.simplify_debts,
    members: group.members
      .filter((m) => m.active)
      .map((m) => ({ id: m.id, name: m.name, is_me: m.is_me, has_account: m.user_id !== null })),
    my_balance: group.my_balance,
    balances: group.balances
      .filter((b) => b.balance.length > 0)
      .map((b) => ({ member: who.get(b.member_id), member_id: b.member_id, balance: b.balance })),
    settle_up: group.settlements.map((s) => ({
      from: who.get(s.from_member_id),
      from_member_id: s.from_member_id,
      to: who.get(s.to_member_id),
      to_member_id: s.to_member_id,
      amount: s.amount,
      currency: s.currency,
    })),
  };
}

function describeExpense(expense: ExpenseView, who: Map<string, string>) {
  return {
    id: expense.id,
    kind: expense.kind,
    description: expense.description,
    category: expense.category,
    amount: expense.amount,
    currency: expense.currency,
    ...(expense.rate !== null
      ? {
          rate: expense.rate,
          rate_source: expense.custom_rate ? "entered" : "market",
          in_group_currency: { amount: expense.group_amount, currency: expense.group_currency },
        }
      : {}),
    date: expense.date,
    note: expense.note || undefined,
    paid_by: expense.paid_by.map((p) => ({ member: who.get(p.member_id) ?? p.member_id, amount: p.amount })),
    split: {
      method: expense.split.method,
      lines: expense.split.lines.map((l) => ({
        member: who.get(l.member_id) ?? l.member_id,
        amount: l.amount,
        ...(l.value !== null ? { value: l.value } : {}),
      })),
    },
    my_share: expense.my_share,
    added_by:
      expense.created_by.via === "agent"
        ? `${expense.created_by.agent_name} for ${expense.created_by.user_name}`
        : expense.created_by.user_name,
  };
}

export function createEvenServer(env: Env, actor: Actor): McpServer {
  const ledger = new Ledger(env, actor);
  const resolve = new Resolver(ledger);
  const server = new McpServer(
    { name: "even", title: "Even", version: VERSION, websiteUrl: env.PUBLIC_URL },
    { instructions: INSTRUCTIONS }
  );

  async function toInput(
    group: GroupView,
    args: {
      description?: string;
      amount?: string | number;
      currency?: string;
      rate?: string | number | null;
      category?: string;
      date?: string;
      note?: string;
      paid_by?: z.infer<typeof payersSchema>;
      split?: z.infer<typeof splitSchema>;
    }
  ): Promise<ExpenseInput> {
    const input: ExpenseInput = {
      description: args.description,
      amount: args.amount,
      currency: args.currency,
      rate: args.rate,
      category: args.category,
      date: args.date,
      note: args.note,
    };
    if (args.paid_by !== undefined) {
      input.paid_by =
        typeof args.paid_by === "string"
          ? [{ member_id: resolve.member(group, args.paid_by).id }]
          : args.paid_by.map((p) => ({ member_id: resolve.member(group, p.member).id, amount: p.amount }));
    }
    if (args.split !== undefined) {
      const method = args.split.method ?? "equal";
      if (method === "equal") {
        input.split = {
          method,
          lines: args.split.among?.length
            ? args.split.among.map((ref) => ({ member_id: resolve.member(group, ref).id }))
            : args.split.lines?.length
              ? args.split.lines.map((l) => ({ member_id: resolve.member(group, l.member).id }))
              : group.members.filter((m) => m.active).map((m) => ({ member_id: m.id })),
        };
      } else {
        if (!args.split.lines?.length) {
          throw new ApiError(400, "invalid_split", `A ${method} split needs lines: each person with their ${method === "exact" ? "amount" : method === "percent" ? "percentage" : "weight"}.`);
        }
        input.split = {
          method,
          lines: args.split.lines.map((l) => ({ member_id: resolve.member(group, l.member).id, value: l.value })),
        };
      }
    }
    return input;
  }

  server.registerTool(
    "whoami",
    {
      title: "Who am I",
      description: "The user this connector acts for, their default currency, groups, and the spending categories.",
      annotations: { readOnlyHint: true },
    },
    () =>
      run(async () => {
        const [me, groups] = await Promise.all([ledger.me(), ledger.listGroups()]);
        return {
          user: { name: me.name, default_currency: me.default_currency },
          groups: groups.map((g) => ({ id: g.id, name: g.kind === "personal" ? "personal" : g.name, my_balance: g.my_balance })),
          categories: CATEGORIES,
          today_time_zone: actor.timeZone,
        };
      })
  );

  server.registerTool(
    "list_groups",
    {
      title: "List groups",
      description: "All of the user's groups with their own balance in each (positive: others owe the user).",
      annotations: { readOnlyHint: true },
    },
    () =>
      run(async () => ({
        groups: (await ledger.listGroups()).map((g) => ({
          id: g.id,
          name: g.kind === "personal" ? "personal" : g.name,
          kind: g.kind,
          emoji: g.emoji,
          default_currency: g.default_currency,
          members: g.member_count,
          my_balance: g.my_balance,
          updated_at: g.updated_at,
        })),
      }))
  );

  server.registerTool(
    "get_group",
    {
      title: "Get group",
      description: "A group's members, everyone's balance, and the suggested payments to settle up.",
      inputSchema: { group: groupRef },
      annotations: { readOnlyHint: true },
    },
    ({ group }) => run(async () => describeGroup(await resolve.group(group)))
  );

  server.registerTool(
    "create_group",
    {
      title: "Create group",
      description:
        "Create a shared group with the user in it. Other people are added by name; they can claim their spot later from an invite link.",
      inputSchema: {
        name: z.string().min(1).max(60),
        emoji: z.string().max(16).optional(),
        currency: z
          .string()
          .length(3)
          .optional()
          .describe("The group's currency, e.g. TWD, JPY, USD: balances and settle-up are in it. Defaults to the user's."),
        members: z.array(z.string().min(1).max(60)).optional().describe("Names of the other people."),
      },
    },
    (args) =>
      run(async () =>
        describeGroup(
          await ledger.createGroup({ name: args.name, emoji: args.emoji, default_currency: args.currency, members: args.members })
        )
      )
  );

  server.registerTool(
    "update_group",
    {
      title: "Update group",
      description:
        "Rename a group or change its emoji, its currency, or whether debts are simplified. Changing the currency re-converts every expense at the market rate of its date (entered rates are carried over).",
      inputSchema: {
        group: groupRef,
        name: z.string().min(1).max(60).optional(),
        emoji: z.string().max(16).optional(),
        currency: z.string().length(3).optional(),
        simplify_debts: z.boolean().optional(),
      },
    },
    (args) =>
      run(async () => {
        const group = await resolve.group(args.group);
        return describeGroup(
          await ledger.updateGroup(group.id, {
            name: args.name,
            emoji: args.emoji,
            default_currency: args.currency,
            simplify_debts: args.simplify_debts,
          })
        );
      })
  );

  server.registerTool(
    "add_member",
    {
      title: "Add person",
      description: "Add someone to a shared group by name. They don't need the app; send them an invite link to claim the spot.",
      inputSchema: { group: groupRef, name: z.string().min(1).max(60) },
    },
    (args) =>
      run(async () => {
        const group = await resolve.group(args.group);
        return { group: group.name, member: await ledger.addMember(group.id, args.name) };
      })
  );

  server.registerTool(
    "create_invite_link",
    {
      title: "Create invite link",
      description:
        "A link that lets someone join the group in the Even app (valid 14 days). Pass claim to let them take over an existing person's spot and history.",
      inputSchema: { group: groupRef, claim: z.string().optional().describe("Member to hand over (name or ID).") },
    },
    (args) =>
      run(async () => {
        const group = await resolve.group(args.group);
        const member = args.claim ? resolve.member(group, args.claim, { activeOnly: true }) : null;
        return ledger.createInvite(group.id, member?.id);
      })
  );

  server.registerTool(
    "list_expenses",
    {
      title: "List expenses",
      description: "Expenses and payments in a group, newest first. Filter by text, category or date range; page with cursor.",
      inputSchema: {
        group: groupRef,
        query: z.string().optional().describe("Text to find in descriptions and notes."),
        category: category.optional(),
        from: date.optional(),
        to: date.optional(),
        limit: z.number().int().min(1).max(200).optional(),
        cursor: z.string().optional().describe("The next value from a previous call."),
      },
      annotations: { readOnlyHint: true },
    },
    (args) =>
      run(async () => {
        const group = await resolve.group(args.group);
        const page = await ledger.listExpenses(group.id, {
          q: args.query,
          category: args.category,
          from: args.from,
          to: args.to,
          limit: args.limit ?? 30,
          before: args.cursor,
        });
        const who = names(group);
        return { group: describeGroup(group).name, expenses: page.expenses.map((e) => describeExpense(e, who)), next: page.next };
      })
  );

  server.registerTool(
    "get_expense",
    {
      title: "Get expense",
      description: "One expense or payment with who paid and how it was split.",
      inputSchema: { expense_id: z.string() },
      annotations: { readOnlyHint: true },
    },
    (args) =>
      run(async () => {
        const expense = await ledger.getExpense(args.expense_id);
        const group = await ledger.getGroup(expense.group_id);
        return { group: describeGroup(group).name, expense: describeExpense(expense, names(group)) };
      })
  );

  server.registerTool(
    "add_expense",
    {
      title: "Add expense",
      description:
        "Record spending. In group \"personal\" it's the user's own bookkeeping; in a shared group it's split between people. Defaults: group currency, today, paid by the user, equal split among everyone. Answers with the expense and the group's balances including it.",
      inputSchema: {
        group: groupRef.default("personal"),
        description: z.string().min(1).max(200),
        amount,
        currency: z.string().length(3).optional(),
        rate: rate.optional(),
        category: category.optional(),
        date: date.optional(),
        note: z.string().max(1000).optional(),
        paid_by: payersSchema.optional(),
        split: splitSchema.optional(),
      },
    },
    (args) =>
      run(async () => {
        const group = await resolve.group(args.group);
        const expense = await ledger.createExpense(group.id, await toInput(group, args));
        const updated = await ledger.getGroup(group.id);
        return { expense: describeExpense(expense, names(updated)), group: describeGroup(updated) };
      })
  );

  server.registerTool(
    "update_expense",
    {
      title: "Update expense",
      description:
        "Change an expense. Only the fields given change; paid_by and split, when given, replace the old ones. Changing the amount of an exact split needs new lines. Answers with the expense and the group's balances after the change.",
      inputSchema: {
        expense_id: z.string(),
        description: z.string().min(1).max(200).optional(),
        amount: amount.optional(),
        currency: z.string().length(3).optional(),
        rate: rate.nullable().optional().describe("New exchange rate; null goes back to the market rate of the date."),
        category: category.optional(),
        date: date.optional(),
        note: z.string().max(1000).optional(),
        paid_by: payersSchema.optional(),
        split: splitSchema.optional(),
      },
    },
    (args) =>
      run(async () => {
        const current = await ledger.getExpense(args.expense_id);
        const group = await ledger.getGroup(current.group_id);
        const expense = await ledger.updateExpense(args.expense_id, await toInput(group, args));
        const updated = await ledger.getGroup(group.id);
        return { expense: describeExpense(expense, names(updated)), group: describeGroup(updated) };
      })
  );

  server.registerTool(
    "delete_expense",
    {
      title: "Delete expense",
      description: "Delete an expense or payment. Confirm with the user first. Answers with the group's balances without it.",
      inputSchema: { expense_id: z.string() },
      annotations: { destructiveHint: true },
    },
    (args) =>
      run(async () => {
        const groupId = await ledger.deleteExpense(args.expense_id);
        return { deleted: args.expense_id, group: describeGroup(await ledger.getGroup(groupId)) };
      })
  );

  server.registerTool(
    "record_payment",
    {
      title: "Record payment",
      description:
        "Record that one person paid another back (settling up). get_group lists the suggested payments. Answers with the payment and the group's balances after it.",
      inputSchema: {
        group: groupRef,
        from: z.string().describe('Who paid: name, member ID, or "me".'),
        to: z.string().describe('Who received it: name, member ID, or "me".'),
        amount,
        currency: z.string().length(3).optional(),
        rate: rate.optional(),
        date: date.optional(),
        note: z.string().max(1000).optional(),
      },
    },
    (args) =>
      run(async () => {
        const group = await resolve.group(args.group);
        const payment = await ledger.recordPayment(group.id, {
          from_member_id: resolve.member(group, args.from).id,
          to_member_id: resolve.member(group, args.to).id,
          amount: args.amount,
          currency: args.currency,
          rate: args.rate,
          date: args.date,
          note: args.note,
        });
        const updated = await ledger.getGroup(group.id);
        return { payment: describeExpense(payment, names(group)), group: describeGroup(updated) };
      })
  );

  server.registerTool(
    "get_balances",
    {
      title: "Get balances",
      description: "Across all shared groups: what the user owes and is owed, and the payments that would settle the user's part.",
      annotations: { readOnlyHint: true },
    },
    () =>
      run(async () => {
        const groups = (await ledger.listGroups()).filter((g) => g.kind === "shared");
        const details = await Promise.all(groups.map((g) => ledger.getGroup(g.id)));
        const totals = new Map<string, number>();
        const result = details.map((group) => {
          const who = names(group);
          const me = group.my_member_id;
          return {
            group: group.name,
            group_id: group.id,
            my_balance: group.my_balance,
            my_payments: group.settlements
              .filter((s) => s.from_member_id === me || s.to_member_id === me)
              .map((s) =>
                s.from_member_id === me
                  ? { i_pay: who.get(s.to_member_id), amount: s.amount, currency: s.currency }
                  : { pays_me: who.get(s.from_member_id), amount: s.amount, currency: s.currency }
              ),
          };
        });
        for (const group of details) {
          for (const m of group.my_balance) {
            const minor = (m.amount.startsWith("-") ? -1 : 1) * toMinor(m.amount.replace(/^-/, ""), m.currency, { allowZero: true });
            totals.set(m.currency, (totals.get(m.currency) ?? 0) + minor);
          }
        }
        return {
          overall: [...totals].map(([currency, net]) => ({ currency, net: fromMinor(net, currency) })),
          groups: result.filter((g) => g.my_balance.length > 0 || g.my_payments.length > 0),
          settled_groups: result.filter((g) => g.my_balance.length === 0).map((g) => g.group),
        };
      })
  );

  server.registerTool(
    "spending_summary",
    {
      title: "Spending summary",
      description:
        "Spending by category and month, this month unless given, with every currency converted into one (the user's default unless given). scope \"me\" (default): the user's own share across personal and shared groups, or one group. scope \"group\": everything spent in one group, whoever paid.",
      inputSchema: {
        from: date.optional(),
        to: date.optional(),
        currency: z.string().length(3).optional(),
        group: groupRef.optional().describe("Limit to one group (required for scope group)."),
        scope: z.enum(["me", "group"]).optional(),
      },
      annotations: { readOnlyHint: true },
    },
    (args) =>
      run(async () => {
        const group = args.group ? await resolve.group(args.group) : null;
        return ledger.spending({ from: args.from, to: args.to, currency: args.currency, group_id: group?.id, scope: args.scope });
      })
  );

  server.registerTool(
    "recent_activity",
    {
      title: "Recent activity",
      description: "What changed recently across the user's groups (or one group), including changes made by agents.",
      inputSchema: { group: groupRef.optional(), limit: z.number().int().min(1).max(100).optional() },
      annotations: { readOnlyHint: true },
    },
    (args) =>
      run(async () => {
        const group = args.group ? await resolve.group(args.group) : null;
        const page = await ledger.listActivity({ group_id: group?.id, limit: args.limit ?? 20 });
        return {
          activity: page.activity.map((a) => ({
            when: a.created_at,
            group: a.group_name,
            summary: a.summary,
            expense_id: a.expense_id ?? undefined,
          })),
        };
      })
  );

  return server;
}
