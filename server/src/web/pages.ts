/**
 * The few web pages Even has: home, privacy, join links, and the page an
 * agent's sign-in lands on while the person approves it on their phone.
 * Text comes in English, Traditional and Simplified Chinese.
 */
import type { Lang } from "../env.js";
import { formatCode } from "../auth/connect.js";

export function escapeHtml(value: string): string {
  return value.replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]!);
}

const STRINGS = {
  en: {
    tagline: "Bookkeeping and bill splitting for family and friends — and their AI agents.",
    agentsTitle: "Connect your AI agent",
    agentsBody:
      "Add this URL as a custom connector in Claude, ChatGPT or any MCP client. You'll approve it in the Even app on your iPhone.",
    privacy: "Privacy",
    joinTitle: "You're invited to {group}",
    joinBody: "Open this link on your iPhone to join the group in Even.",
    openApp: "Open in Even",
    getApp: "Don't have Even yet? Get it on TestFlight",
    noApp: "Even is in private testing. Ask the person who invited you for a TestFlight invitation.",
    inviteGone: "This invite link has expired or doesn't exist. Ask for a new one.",
    connectTitle: "Connect {client} to Even",
    connectLead: "{client} wants to read and add to your Even groups and expenses as you.",
    connectSteps: "Scan this with your iPhone's camera, or open Even → Settings → Agents → Connect an agent and enter:",
    connectWaiting: "Waiting for approval on your phone…",
    connectSendsTo: "Access will be sent to {host}.",
    connectLoopback: "Access goes to a program on a computer. Continue only if you just started connecting from it.",
    connectVerified: "Published by {domain}.",
    connectUnverified: "This app named itself; its name isn't verified.",
    cancel: "Cancel",
    expired: "This request expired. Go back to your agent and connect again.",
    phoneTitle: "Approve on your iPhone",
    phoneBody: "Open this link on the iPhone where Even is installed, or enter this code in Even → Settings → Agents:",
    notApproved: "This connection wasn't approved. Go back to your agent and try again.",
    notAllowed: "This app's sign-in callback isn't allowed for Even.",
    unverifiable: "This app could not be verified.",
  },
  "zh-Hant": {
    tagline: "和家人朋友一起記帳、分帳，也讓你的 AI 助理一起來。",
    agentsTitle: "連接你的 AI 助理",
    agentsBody: "在 Claude、ChatGPT 或任何 MCP 用戶端加入這個網址作為自訂連接器，然後在 iPhone 上的 Even 核准。",
    privacy: "隱私權",
    joinTitle: "邀請你加入「{group}」",
    joinBody: "在 iPhone 上開啟這個連結，就能在 Even 加入群組。",
    openApp: "在 Even 中開啟",
    getApp: "還沒有 Even？透過 TestFlight 取得",
    noApp: "Even 目前為私人測試。請向邀請你的人索取 TestFlight 邀請。",
    inviteGone: "這個邀請連結已過期或不存在，請再要一個新的。",
    connectTitle: "將 {client} 連接到 Even",
    connectLead: "{client} 想以你的身分讀取並新增你在 Even 的群組與帳目。",
    connectSteps: "用 iPhone 相機掃描，或打開 Even → 設定 → AI 助理 → 連接助理，輸入：",
    connectWaiting: "等待你在手機上核准…",
    connectSendsTo: "授權將傳送到 {host}。",
    connectLoopback: "授權會傳給電腦上的程式。只有在你剛從那裡開始連接時才繼續。",
    connectVerified: "發布者：{domain}。",
    connectUnverified: "這個 App 的名稱是自己填寫的，未經驗證。",
    cancel: "取消",
    expired: "這個請求已過期。請回到你的助理重新連接。",
    phoneTitle: "在 iPhone 上核准",
    phoneBody: "在安裝了 Even 的 iPhone 上開啟這個連結，或在 Even → 設定 → AI 助理 輸入這組代碼：",
    notApproved: "這次連接沒有被核准。請回到你的助理再試一次。",
    notAllowed: "Even 不允許這個 App 的登入回呼網址。",
    unverifiable: "無法驗證這個 App。",
  },
  "zh-Hans": {
    tagline: "和家人朋友一起记账、分账，也让你的 AI 助理一起来。",
    agentsTitle: "连接你的 AI 助理",
    agentsBody: "在 Claude、ChatGPT 或任何 MCP 客户端添加这个网址作为自定义连接器，然后在 iPhone 上的 Even 批准。",
    privacy: "隐私",
    joinTitle: "邀请你加入「{group}」",
    joinBody: "在 iPhone 上打开这个链接，就能在 Even 加入群组。",
    openApp: "在 Even 中打开",
    getApp: "还没有 Even？通过 TestFlight 获取",
    noApp: "Even 目前为私人测试。请向邀请你的人索取 TestFlight 邀请。",
    inviteGone: "这个邀请链接已过期或不存在，请再要一个新的。",
    connectTitle: "将 {client} 连接到 Even",
    connectLead: "{client} 想以你的身份读取并添加你在 Even 的群组和账目。",
    connectSteps: "用 iPhone 相机扫描，或打开 Even → 设置 → AI 助理 → 连接助理，输入：",
    connectWaiting: "等待你在手机上批准…",
    connectSendsTo: "授权将发送到 {host}。",
    connectLoopback: "授权会发给电脑上的程序。只有在你刚从那里开始连接时才继续。",
    connectVerified: "发布者：{domain}。",
    connectUnverified: "这个 App 的名称是自己填写的，未经验证。",
    cancel: "取消",
    expired: "这个请求已过期。请回到你的助理重新连接。",
    phoneTitle: "在 iPhone 上批准",
    phoneBody: "在安装了 Even 的 iPhone 上打开这个链接，或在 Even → 设置 → AI 助理 输入这个代码：",
    notApproved: "这次连接没有被批准。请回到你的助理再试一次。",
    notAllowed: "Even 不允许这个 App 的登录回调网址。",
    unverifiable: "无法验证这个 App。",
  },
} satisfies Record<Lang, Record<string, string>>;

export type PageKey = keyof (typeof STRINGS)["en"];

export function t(lang: Lang, key: PageKey, values: Record<string, string> = {}): string {
  return STRINGS[lang][key].replace(/\{(\w+)\}/g, (_, name: string) => values[name] ?? "");
}

const LOGO = `<svg class="logo" viewBox="0 0 64 64" aria-hidden="true"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#2c2c30"/><stop offset="1" stop-color="#111113"/></linearGradient></defs><rect width="64" height="64" rx="15" fill="url(#g)"/><rect x="15" y="22" width="34" height="7" rx="3.5" fill="#f5f5f7"/><rect x="15" y="35" width="34" height="7" rx="3.5" fill="#f9ba2b"/></svg>`;

const STYLE = `:root{color-scheme:dark;--bg:#111113;--card:#1d1d20;--text:#f5f5f7;--muted:#8e8e95;--accent:#f9ba2b;--on-accent:#1a1405;--line:#2e2e33;--warn:#ff7466;--fill:#2a2a2e}
*{box-sizing:border-box}body{margin:0;font:17px/1.47 -apple-system,BlinkMacSystemFont,"SF Pro Text","PingFang TC","PingFang SC",system-ui,sans-serif;background:var(--bg);color:var(--text);-webkit-font-smoothing:antialiased}
main{max-width:30rem;margin:0 auto;padding:3rem 1rem}.card{background:var(--card);border-radius:22px;padding:1.75rem;box-shadow:none}
.logo{width:56px;height:56px;display:block;margin-bottom:1rem}h1{font-size:1.6rem;line-height:1.2;margin:0 0 .5rem}p{margin:.6rem 0}.muted{color:var(--muted);font-size:.95rem}
.button{display:block;text-align:center;background:var(--accent);color:var(--on-accent);text-decoration:none;font-weight:600;border:0;border-radius:14px;padding:.85rem 1rem;margin-top:1rem;font-size:1rem;width:100%;cursor:pointer}
.button.secondary{background:transparent;color:var(--accent);border:1px solid var(--line)}
.code{font:600 2rem/1 ui-monospace,"SF Mono",Menlo,monospace;letter-spacing:.12em;text-align:center;padding:1rem;border:1px dashed var(--line);border-radius:14px;margin:1rem 0;user-select:all}
.qr{background:#ffffff;border-radius:16px;padding:12px;width:220px;height:220px;margin:1.25rem auto}.qr svg{width:100%;height:100%;display:block}
.url{font:500 .95rem ui-monospace,"SF Mono",Menlo,monospace;background:var(--fill);padding:.75rem;border-radius:10px;overflow-wrap:anywhere;user-select:all}
.warn{color:var(--warn)}.spinner{display:inline-block;width:.9em;height:.9em;border:2px solid var(--line);border-top-color:var(--accent);border-radius:50%;animation:s 1s linear infinite;vertical-align:-2px;margin-right:.4em}@keyframes s{to{transform:rotate(360deg)}}
footer{text-align:center;margin-top:1.5rem}footer a{color:var(--muted)}@media (max-width:420px){.code{font-size:1.6rem}}`;

export function page(lang: Lang, title: string, body: string, options: { nonce?: string; script?: string } = {}): string {
  const htmlLang = lang === "en" ? "en" : lang;
  const script = options.script && options.nonce ? `<script nonce="${options.nonce}">${options.script}</script>` : "";
  return `<!doctype html>
<html lang="${htmlLang}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${escapeHtml(title)}</title><style>${STYLE}</style></head>
<body><main><div class="card">${LOGO}${body}</div></main>${script}</body></html>`;
}

/** Headers for an HTML page. `formAction` lists where its forms may submit to, including after redirects. */
export function htmlHeaders(options: { nonce?: string; formAction?: string; headers?: Headers } = {}): Headers {
  const headers = options.headers ?? new Headers();
  headers.set("Content-Type", "text/html; charset=utf-8");
  headers.set("Cache-Control", "no-store");
  headers.set("Referrer-Policy", "no-referrer");
  const csp = [
    "default-src 'none'",
    "style-src 'unsafe-inline'",
    "img-src data:",
    options.nonce ? `script-src 'nonce-${options.nonce}'; connect-src 'self'` : "",
    `form-action ${options.formAction ?? "'self'"}`,
    "frame-ancestors 'none'",
    "base-uri 'none'",
  ].filter(Boolean);
  headers.set("Content-Security-Policy", csp.join("; "));
  return headers;
}

export function messagePage(lang: Lang, message: string, status = 400): Response {
  return new Response(page(lang, "Even", `<p>${escapeHtml(message)}</p>`), { status, headers: htmlHeaders() });
}

export function homePage(lang: Lang, origin: string): Response {
  return new Response(
    page(
      lang,
      "Even",
      `<h1>Even</h1><p>${escapeHtml(t(lang, "tagline"))}</p>
<h2 style="font-size:1.1rem;margin-top:1.5rem">${escapeHtml(t(lang, "agentsTitle"))}</h2>
<p class="muted">${escapeHtml(t(lang, "agentsBody"))}</p><p class="url">${escapeHtml(origin)}/mcp</p>
<footer><a href="/privacy">${escapeHtml(t(lang, "privacy"))}</a></footer>`
    ),
    { headers: htmlHeaders() }
  );
}

export function privacyPage(lang: Lang): Response {
  const body =
    lang === "en"
      ? `<h1>Privacy</h1>
<p>Even stores what you put into it — your name, the groups you join, and the expenses and payments in them — so that you and the people in your groups can see them. Signing in with Apple gives Even a private identifier and, if you choose, an email address. Nothing is sold, shared with advertisers, or used for tracking.</p>
<p>Data lives on Cloudflare (D1 database) in the operator's account. People in a group see that group's members, expenses and activity. AI agents you approve can read and change your data as you; you can disconnect them at any time in Settings → Agents.</p>
<p>Deleting your account in Settings removes your profile, personal ledger, sign-ins and agent connections. Expenses you shared with others stay in those groups under your name so their balances remain correct.</p>
<p>Questions: contact@example.com</p>`
      : lang === "zh-Hant"
        ? `<h1>隱私權</h1>
<p>Even 只保存你輸入的內容——你的名字、加入的群組，以及其中的帳目與還款——讓你和群組裡的人能看到。使用 Apple 登入時，Even 會取得一個私人識別碼，以及你選擇提供的電子郵件。資料不會出售、不會提供給廣告商，也不會用於追蹤。</p>
<p>資料存放在營運者帳號下的 Cloudflare（D1 資料庫）。群組成員可以看到該群組的成員、帳目和動態。你核准的 AI 助理可以用你的身分讀取和修改資料，你隨時可以在「設定 → AI 助理」中斷連接。</p>
<p>在設定中刪除帳號會移除你的個人資料、個人帳本、登入狀態和助理連接。你和他人共享的帳目會以你的名字留在那些群組中，讓大家的餘額保持正確。</p>
<p>問題請寄至：contact@example.com</p>`
        : `<h1>隐私</h1>
<p>Even 只保存你输入的内容——你的名字、加入的群组，以及其中的账目与还款——让你和群组里的人能看到。使用 Apple 登录时，Even 会获得一个私人标识符，以及你选择提供的电子邮件。数据不会出售、不会提供给广告商，也不会用于追踪。</p>
<p>数据存放在运营者账号下的 Cloudflare（D1 数据库）。群组成员可以看到该群组的成员、账目和动态。你批准的 AI 助理可以用你的身份读取和修改数据，你随时可以在「设置 → AI 助理」断开连接。</p>
<p>在设置中删除账号会移除你的个人资料、个人账本、登录状态和助理连接。你和他人共享的账目会以你的名字留在那些群组中，让大家的余额保持正确。</p>
<p>问题请发送至：contact@example.com</p>`;
  return new Response(page(lang, t(lang, "privacy"), body), { headers: htmlHeaders() });
}

export function joinPage(lang: Lang, code: string, group: { name: string; emoji: string | null } | null, testflightUrl?: string): Response {
  if (!group) return messagePage(lang, t(lang, "inviteGone"), 404);
  const title = t(lang, "joinTitle", { group: `${group.emoji ? `${group.emoji} ` : ""}${group.name}` });
  const get = testflightUrl
    ? `<a class="button secondary" href="${escapeHtml(testflightUrl)}">${escapeHtml(t(lang, "getApp"))}</a>`
    : `<p class="muted">${escapeHtml(t(lang, "noApp"))}</p>`;
  return new Response(
    page(
      lang,
      title,
      `<h1>${escapeHtml(title)}</h1><p>${escapeHtml(t(lang, "joinBody"))}</p>
<a class="button" href="even://join/${encodeURIComponent(code)}">${escapeHtml(t(lang, "openApp"))}</a>${get}`
    ),
    { headers: htmlHeaders() }
  );
}

/** Shown when /connect/<id> opens in a browser instead of the app (e.g. on a computer). */
export function connectFallbackPage(lang: Lang, id: string, code: string | null): Response {
  if (!code) return messagePage(lang, t(lang, "expired"), 404);
  return new Response(
    page(
      lang,
      t(lang, "phoneTitle"),
      `<h1>${escapeHtml(t(lang, "phoneTitle"))}</h1><p>${escapeHtml(t(lang, "phoneBody"))}</p>
<div class="code">${escapeHtml(formatCode(code))}</div>
<a class="button" href="even://connect/${encodeURIComponent(id)}">${escapeHtml(t(lang, "openApp"))}</a>`
    ),
    { headers: htmlHeaders() }
  );
}

export interface AuthorizeView {
  handle: string;
  connectionId: string;
  code: string;
  qrSvg: string;
  clientName: string;
  clientDomain: string | null;
  redirectHost: string;
  redirectIsLoopback: boolean;
}

/** The page an agent's OAuth sign-in shows while the person approves it in the app. */
export function authorizePage(lang: Lang, view: AuthorizeView, nonce: string): string {
  const client = escapeHtml(view.clientName);
  const fill = (key: PageKey, values: Record<string, string> = {}) => escapeHtml(t(lang, key, values));
  const hidden = (decision: string) =>
    `<input type="hidden" name="handle" value="${escapeHtml(view.handle)}"><input type="hidden" name="connection" value="${escapeHtml(view.connectionId)}"><input type="hidden" name="decision" value="${decision}">`;
  const body = `<h1>${t(lang, "connectTitle", { client })}</h1>
<p>${t(lang, "connectLead", { client: `<strong>${client}</strong>` })}</p>
<p class="muted">${view.clientDomain ? fill("connectVerified", { domain: view.clientDomain }) : fill("connectUnverified")} ${fill("connectSendsTo", { host: view.redirectHost })}</p>
${view.redirectIsLoopback ? `<p class="warn">${fill("connectLoopback")}</p>` : ""}
<div class="qr">${view.qrSvg}</div>
<p class="muted">${fill("connectSteps")}</p>
<div class="code">${escapeHtml(formatCode(view.code))}</div>
<a class="button" href="even://connect/${encodeURIComponent(view.connectionId)}">${fill("openApp")}</a>
<p id="status" class="muted" style="text-align:center;margin-top:1.25rem"><span class="spinner"></span>${fill("connectWaiting")}</p>
<form id="approve" method="post" action="/authorize">${hidden("approve")}</form>
<form id="deny" method="post" action="/authorize">${hidden("deny")}<button class="button secondary">${fill("cancel")}</button></form>`;
  const script = `(function(){var id=${JSON.stringify(view.connectionId)},done=false;
function tick(){if(done)return;fetch("/connect/"+encodeURIComponent(id)+"/status",{cache:"no-store"}).then(function(r){return r.json()}).then(function(s){
if(s.status==="approved"){done=true;document.getElementById("approve").submit();return}
if(s.status==="denied"){done=true;document.getElementById("deny").submit();return}
if(s.status==="expired"){done=true;document.getElementById("status").textContent=${JSON.stringify(t(lang, "expired"))};return}
setTimeout(tick,1500)}).catch(function(){setTimeout(tick,3000)})}
setTimeout(tick,1500)})();`;
  return page(lang, t(lang, "connectTitle", { client: view.clientName }), body, { nonce, script });
}
