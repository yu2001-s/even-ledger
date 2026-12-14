import type { OAuthHelpers } from "@cloudflare/workers-oauth-provider";

export interface Env {
  DB: D1Database;
  /** Grants and tokens of the OAuth provider, plus pending agent connections. */
  OAUTH_KV: KVNamespace;
  OAUTH_PROVIDER: OAuthHelpers;
  /** Canonical origin, e.g. https://even.example.workers.dev. */
  PUBLIC_URL: string;
  /** The iOS app's bundle ID: audience of Sign in with Apple identity tokens. */
  APPLE_BUNDLE_ID: string;
  APPLE_TEAM_ID: string;
  /** Public TestFlight link shown on join pages, when there is one. */
  TESTFLIGHT_URL?: string;
  /** Extra exact OAuth callback URLs, comma-separated, beyond Claude, ChatGPT, Cursor and loopback. */
  OAUTH_REDIRECT_URIS?: string;
  /** "1" enables POST /v1/auth/dev. Only ever set in .dev.vars for local development. */
  DEV_LOGIN?: string;
}

/** Who is acting: a person in the app, or their agent. */
export interface Actor {
  userId: string;
  via: "app" | "agent";
  /** The agent's name ("Claude"), for writes made through the connector or a personal access token. */
  agentName: string | null;
  /** IANA time zone used for "today" when no date is given. */
  timeZone: string;
  /** Preferred language for generated text: "en", "zh-Hant" or "zh-Hans". */
  lang: Lang;
}

export type Lang = "en" | "zh-Hant" | "zh-Hans";
