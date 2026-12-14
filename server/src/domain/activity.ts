/**
 * Activity rows store structured details; the summary is rendered per reader
 * in English, Traditional or Simplified Chinese.
 */
import type { Lang } from "../env.js";
import { display } from "./money.js";

export type ActivityAction =
  | "group.created"
  | "group.updated"
  | "member.added"
  | "member.joined"
  | "member.removed"
  | "expense.created"
  | "expense.updated"
  | "expense.deleted"
  | "payment.created"
  | "group.imported";

export interface ActivityDetails {
  group_name?: string;
  member_name?: string;
  /** member.removed: the member left on their own. */
  left?: boolean;
  description?: string;
  amount?: number;
  currency?: string;
  from_name?: string;
  to_name?: string;
  /** group.imported: how many entries came in, and from where. */
  count?: number;
  source?: string;
}

interface ActorText {
  name: string;
  via: "app" | "agent";
  agentName: string | null;
}

export function actorLabel(actor: ActorText, lang: Lang): string {
  if (actor.via !== "agent") return actor.name;
  const agent = actor.agentName || "Agent";
  return lang === "en" ? `${agent} for ${actor.name}` : `${agent}（代 ${actor.name}）`;
}

const TEMPLATES: Record<Lang, Record<string, string>> = {
  en: {
    "group.created": "{actor} created “{group}”",
    "group.updated": "{actor} updated the group settings",
    "member.added": "{actor} added {member}",
    "member.joined": "{member} joined",
    "member.removed": "{actor} removed {member}",
    "member.left": "{member} left the group",
    "expense.created": "{actor} added “{description}” ({amount})",
    "expense.updated": "{actor} updated “{description}” ({amount})",
    "expense.deleted": "{actor} deleted “{description}” ({amount})",
    "payment.created": "{actor} recorded {from} paid {to} {amount}",
    "group.imported": "{actor} imported {count} entries from “{source}”",
  },
  "zh-Hant": {
    "group.created": "{actor} 建立了「{group}」",
    "group.updated": "{actor} 更新了群組設定",
    "member.added": "{actor} 新增了 {member}",
    "member.joined": "{member} 加入了群組",
    "member.removed": "{actor} 移除了 {member}",
    "member.left": "{member} 離開了群組",
    "expense.created": "{actor} 新增了「{description}」（{amount}）",
    "expense.updated": "{actor} 修改了「{description}」（{amount}）",
    "expense.deleted": "{actor} 刪除了「{description}」（{amount}）",
    "payment.created": "{actor} 記錄了 {from} 付給 {to} {amount}",
    "group.imported": "{actor} 從「{source}」匯入了 {count} 筆帳",
  },
  "zh-Hans": {
    "group.created": "{actor} 创建了「{group}」",
    "group.updated": "{actor} 更新了群组设置",
    "member.added": "{actor} 添加了 {member}",
    "member.joined": "{member} 加入了群组",
    "member.removed": "{actor} 移除了 {member}",
    "member.left": "{member} 退出了群组",
    "expense.created": "{actor} 添加了「{description}」（{amount}）",
    "expense.updated": "{actor} 修改了「{description}」（{amount}）",
    "expense.deleted": "{actor} 删除了「{description}」（{amount}）",
    "payment.created": "{actor} 记录了 {from} 付给 {to} {amount}",
    "group.imported": "{actor} 从「{source}」导入了 {count} 笔账",
  },
};

export function renderSummary(action: string, details: ActivityDetails, actor: ActorText, lang: Lang): string {
  const key = action === "member.removed" && details.left ? "member.left" : action;
  const template = TEMPLATES[lang][key] ?? TEMPLATES.en[key] ?? action;
  const amount =
    details.amount !== undefined && details.currency ? display(details.amount, details.currency) : "";
  const values: Record<string, string> = {
    actor: actorLabel(actor, lang),
    group: details.group_name ?? "",
    member: details.member_name ?? "",
    description: details.description ?? "",
    amount,
    from: details.from_name ?? "",
    to: details.to_name ?? "",
    count: details.count !== undefined ? details.count.toLocaleString("en-US") : "",
    source: details.source ?? "",
  };
  return template.replace(/\{(\w+)\}/g, (_, name: string) => values[name] ?? "");
}
