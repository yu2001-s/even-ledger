#!/usr/bin/env node
/**
 * Hand the newest processed build to TestFlight testers:
 *   node scripts/testflight-setup.mjs [--contact "First Last,+886912345678,email"] [--info-only]
 *
 * Idempotent. Fills the TestFlight test information (description, feedback
 * email, privacy policy) in English and Traditional Chinese, waits for the
 * newest build to finish processing, adds it to the "Family & Friends"
 * external group with a public link, and submits it for Beta App Review
 * (Apple reviews the first build of a version before outside testers get it).
 * Beta App Review needs a contact; pass --contact once or fill it in App Store
 * Connect → TestFlight → Test Information.
 */
import { asc } from "./asc.mjs";

const BUNDLE_ID = "com.example.even";
const GROUP = "Family & Friends";
const PUBLIC_URL = "https://even.example.workers.dev";
const FEEDBACK_EMAIL = "contact@example.com";

const LOCALIZATIONS = {
  "en-US": {
    description:
      "Even is bookkeeping and bill splitting for family and friends. Track your own spending, share costs in groups, settle up, and let your AI agent (Claude, ChatGPT) add and check expenses for you.",
    whatsNew: "First test build: groups, splits (equal, exact, percent, shares), settle up, personal ledger, stats, and AI agent connections.",
  },
  "zh-Hant": {
    description: "Even 讓你和家人朋友一起記帳、分帳：記錄自己的花費、在群組裡分攤費用、結清，還能讓你的 AI 助理（Claude、ChatGPT）幫你記帳和查帳。",
    whatsNew: "第一個測試版本：群組、分帳（平分、指定金額、百分比、份數）、結清、個人帳本、統計，以及 AI 助理連接。",
  },
};

function fail(message, response) {
  console.error(message, response ? JSON.stringify(response.json).slice(0, 600) : "");
  process.exit(1);
}

async function must(method, path, body) {
  const response = await asc(method, path, body);
  if (response.status >= 300) fail(`${method} ${path} → ${response.status}`, response);
  return response.json;
}

const args = process.argv.slice(2);
const contactArg = args.includes("--contact") ? args[args.indexOf("--contact") + 1] : null;

const apps = await must("GET", `/v1/apps?filter[bundleId]=${BUNDLE_ID}`);
const app = apps.data[0];
if (!app) fail(`No App Store Connect app for ${BUNDLE_ID}. Create it in App Store Connect → Apps → New App first.`);
console.log(`App: ${app.attributes.name} (${app.id})`);

// Test information, per language.
const existing = await must("GET", `/v1/apps/${app.id}/betaAppLocalizations`);
for (const [locale, text] of Object.entries(LOCALIZATIONS)) {
  const attributes = {
    description: text.description,
    feedbackEmail: FEEDBACK_EMAIL,
    privacyPolicyUrl: `${PUBLIC_URL}/privacy`,
    marketingUrl: PUBLIC_URL,
  };
  const current = existing.data.find((l) => l.attributes.locale === locale);
  if (current) {
    await must("PATCH", `/v1/betaAppLocalizations/${current.id}`, { data: { type: "betaAppLocalizations", id: current.id, attributes } });
  } else {
    await must("POST", "/v1/betaAppLocalizations", {
      data: { type: "betaAppLocalizations", attributes: { ...attributes, locale }, relationships: { app: { data: { type: "apps", id: app.id } } } },
    });
  }
}
console.log("Test information set (en-US, zh-Hant).");

// Beta App Review contact.
const review = await must("GET", `/v1/apps/${app.id}/betaAppReviewDetail`);
if (contactArg) {
  const [name, phone, email] = contactArg.split(",").map((s) => s.trim());
  const parts = name.split(" ");
  const last = parts.length > 1 ? parts.pop() : parts[0];
  const first = parts.join(" ");
  await must("PATCH", `/v1/betaAppReviewDetails/${review.data.id}`, {
    data: {
      type: "betaAppReviewDetails",
      id: review.data.id,
      attributes: {
        contactFirstName: first,
        contactLastName: last,
        contactPhone: phone,
        contactEmail: email || FEEDBACK_EMAIL,
        demoAccountRequired: false,
        notes:
          "Sign in with Apple creates an account. To try sharing, create a group, add people by name, and add expenses. AI agents connect at " +
          `${PUBLIC_URL}/mcp and are approved inside the app (Settings → Agents).`,
      },
    },
  });
  console.log("Beta App Review contact set.");
} else if (!review.data.attributes.contactPhone) {
  console.log("Note: no Beta App Review contact yet; pass --contact \"First Last,+886...,email\" before submitting.");
}
if (args.includes("--info-only")) process.exit(0);

// Newest build, once processed.
let build;
for (let attempt = 0; ; attempt += 1) {
  const builds = await must("GET", `/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=1`);
  build = builds.data[0];
  if (build && build.attributes.processingState === "VALID") break;
  if (build && ["FAILED", "INVALID"].includes(build.attributes.processingState)) fail(`Build ${build.attributes.version} is ${build.attributes.processingState}.`);
  if (attempt > 60) fail("Timed out waiting for the build to finish processing.");
  console.log(build ? `Build ${build.attributes.version} is ${build.attributes.processingState}; waiting…` : "No build yet; waiting…");
  await new Promise((r) => setTimeout(r, 30_000));
}
console.log(`Build ${build.attributes.version} is processed.`);

// What to test.
const buildLocs = await must("GET", `/v1/builds/${build.id}/betaBuildLocalizations`);
for (const [locale, text] of Object.entries(LOCALIZATIONS)) {
  const current = buildLocs.data.find((l) => l.attributes.locale === locale);
  if (current) {
    await must("PATCH", `/v1/betaBuildLocalizations/${current.id}`, {
      data: { type: "betaBuildLocalizations", id: current.id, attributes: { whatsNew: text.whatsNew } },
    });
  } else {
    await must("POST", "/v1/betaBuildLocalizations", {
      data: {
        type: "betaBuildLocalizations",
        attributes: { locale, whatsNew: text.whatsNew },
        relationships: { build: { data: { type: "builds", id: build.id } } },
      },
    });
  }
}

// External group with a public link.
const groups = await must("GET", `/v1/apps/${app.id}/betaGroups`);
let group = groups.data.find((g) => g.attributes.name === GROUP);
if (!group) {
  group = (
    await must("POST", "/v1/betaGroups", {
      data: {
        type: "betaGroups",
        attributes: { name: GROUP, publicLinkEnabled: true, publicLinkLimitEnabled: false, feedbackEnabled: true },
        relationships: { app: { data: { type: "apps", id: app.id } } },
      },
    })
  ).data;
  console.log(`Created group “${GROUP}”.`);
}
await must("POST", `/v1/betaGroups/${group.id}/relationships/builds`, { data: [{ type: "builds", id: build.id }] });
console.log(`Build added to “${GROUP}”.`);

// Beta App Review.
const submissions = await must("GET", `/v1/betaAppReviewSubmissions?filter[build]=${build.id}`);
if (submissions.data.length === 0) {
  const submitted = await asc("POST", "/v1/betaAppReviewSubmissions", {
    data: { type: "betaAppReviewSubmissions", relationships: { build: { data: { type: "builds", id: build.id } } } },
  });
  if (submitted.status >= 300) {
    console.log(`Not submitted for Beta App Review yet: ${JSON.stringify(submitted.json?.errors?.[0]?.detail ?? submitted.json)}`);
  } else {
    console.log("Submitted for Beta App Review.");
  }
} else {
  console.log(`Beta App Review: ${submissions.data[0].attributes.betaReviewState}.`);
}

const fresh = await must("GET", `/v1/betaGroups/${group.id}`);
console.log(`Public TestFlight link: ${fresh.data.attributes.publicLink ?? "(appears after Beta App Review approves the build)"}`);
