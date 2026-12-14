/**
 * Even's Worker. One origin serves:
 *
 * - /v1/*      REST API for the iOS app (session tokens) and agents (personal access tokens)
 * - /mcp       MCP connector over stateless Streamable HTTP, behind OAuth 2.1
 * - /authorize the OAuth approval page: the person approves the agent in the app
 * - /join, /connect, /privacy, /  small web pages, and the app's universal-link file
 *
 * The Worker is its own OAuth authorization server (dynamic client
 * registration for Claude, client ID metadata documents for ChatGPT).
 */
import { AuthorizationError, CimdFetchError, OAuthProvider } from "@cloudflare/workers-oauth-provider";
import { WebStandardStreamableHTTPServerTransport } from "@modelcontextprotocol/sdk/server/webStandardStreamableHttp.js";
import { renderSVG } from "uqr";
import { api } from "./api/routes.js";
import { authenticate, PAT_PREFIX } from "./auth/accounts.js";
import { createConnection, findConnection, takeApproved } from "./auth/connect.js";
import { formActionSources, isAllowedRedirect, parseRedirectList } from "./auth/redirects.js";
import { langFrom } from "./domain/util.js";
import type { Env } from "./env.js";
import { createEvenServer } from "./mcp/server.js";
import {
  authorizePage,
  connectFallbackPage,
  homePage,
  htmlHeaders,
  joinPage,
  messagePage,
  privacyPage,
  t,
} from "./web/pages.js";

const SCOPE = "even";

interface AgentProps {
  userId: string;
  agentName: string;
}

const mcpHandler = {
  async fetch(request: Request, env: Env, ctx: ExecutionContext & { props?: AgentProps }): Promise<Response> {
    if (request.method !== "POST") {
      return Response.json(
        { jsonrpc: "2.0", error: { code: -32000, message: "Method not allowed." }, id: null },
        { status: 405, headers: { Allow: "POST" } }
      );
    }
    const props = ctx.props;
    if (!props?.userId) return new Response("Unauthorized", { status: 401 });
    const server = createEvenServer(env, {
      userId: props.userId,
      via: "agent",
      agentName: props.agentName || "Agent",
      timeZone: request.headers.get("x-timezone") || "Asia/Taipei",
      lang: langFrom(request.headers.get("accept-language")),
    });
    const transport = new WebStandardStreamableHTTPServerTransport({ sessionIdGenerator: undefined, enableJsonResponse: true });
    try {
      await server.connect(transport);
      return await transport.handleRequest(request);
    } finally {
      void server.close();
    }
  },
};

function nonce(): string {
  return btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(16))));
}

async function authorize(request: Request, env: Env, origin: string): Promise<Response> {
  const oauth = env.OAUTH_PROVIDER;
  const lang = langFrom(request.headers.get("accept-language"));
  const extra = parseRedirectList(env.OAUTH_REDIRECT_URIS);
  const formAction = formActionSources(extra);
  try {
    if (request.method === "GET") {
      const authRequest = await oauth.parseAuthRequest(request);
      if (!isAllowedRedirect(authRequest.redirectUri, extra)) return messagePage(lang, t(lang, "notAllowed"), 403);
      const details = await oauth.describeConsent(authRequest);
      const consent = await oauth.beginConsent(authRequest);
      const connection = await createConnection(env, details, consent.handle);
      const scriptNonce = nonce();
      const html = authorizePage(
        lang,
        {
          handle: consent.handle,
          connectionId: connection.id,
          code: connection.code,
          qrSvg: renderSVG(`${origin}/connect/${connection.id}`, { border: 0 }),
          clientName: details.clientName,
          clientDomain: details.clientDomain ?? null,
          redirectHost: details.redirectHost,
          redirectIsLoopback: details.redirectIsLoopback,
        },
        scriptNonce
      );
      return new Response(html, { headers: htmlHeaders({ nonce: scriptNonce, formAction, headers: consent.headers }) });
    }
    if (request.method !== "POST") return messagePage(lang, "Method not allowed.", 405);
    const form = await request.formData();
    const handle = String(form.get("handle") ?? "");
    if (form.get("decision") !== "approve") {
      const denied = await oauth.denyConsent(request, handle);
      return new Response(null, { status: 302, headers: denied.headers });
    }
    const connection = await takeApproved(env, String(form.get("connection") ?? ""), handle);
    if (!connection?.user_id) return messagePage(lang, t(lang, "notApproved"), 403);
    const approved = await oauth.approveConsent(request, handle, { scope: [SCOPE] });
    if (!isAllowedRedirect(approved.request.redirectUri, extra)) return messagePage(lang, t(lang, "notAllowed"), 403);
    const { redirectTo } = await oauth.completeAuthorization({
      request: approved.request,
      userId: connection.user_id,
      metadata: { clientName: connection.client_name },
      scope: [SCOPE],
      props: { userId: connection.user_id, agentName: connection.client_name } satisfies AgentProps,
    });
    approved.headers.set("Location", redirectTo);
    return new Response(null, { status: 302, headers: approved.headers });
  } catch (error) {
    if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
    if (error instanceof AuthorizationError) return messagePage(lang, `${error.description}. ${t(lang, "expired")}`);
    if (error instanceof CimdFetchError) return messagePage(lang, t(lang, "unverifiable"));
    throw error;
  }
}

function appSiteAssociation(env: Env): Response {
  const appID = `${env.APPLE_TEAM_ID}.${env.APPLE_BUNDLE_ID}`;
  return Response.json(
    {
      applinks: { details: [{ appIDs: [appID], components: [{ "/": "/join/*" }, { "/": "/connect/*" }] }] },
      webcredentials: { apps: [appID] },
    },
    { headers: { "Cache-Control": "public, max-age=3600" } }
  );
}

function appHandler(origin: string) {
  return {
    async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
      const { pathname } = new URL(request.url);
      const lang = langFrom(request.headers.get("accept-language"));
      if (pathname.startsWith("/v1/")) return api.fetch(request, env, ctx);
      if (pathname === "/authorize") return authorize(request, env, origin);
      if (pathname === "/.well-known/apple-app-site-association") return appSiteAssociation(env);

      const status = /^\/connect\/([\w-]+)\/status$/.exec(pathname);
      if (status) {
        const connection = await findConnection(env, status[1]);
        return Response.json({ status: connection?.status ?? "expired" }, { headers: { "Cache-Control": "no-store" } });
      }
      const connect = /^\/connect\/([\w-]+)$/.exec(pathname);
      if (connect) {
        const connection = await findConnection(env, connect[1]);
        return connectFallbackPage(lang, connect[1], connection?.status === "pending" ? connection.code : null);
      }
      const join = /^\/join\/([A-Za-z0-9]+)$/.exec(pathname);
      if (join) {
        const group = await env.DB.prepare(
          `SELECT g.name, g.emoji FROM invites i JOIN groups g ON g.id = i.group_id
           WHERE i.code = ? AND i.expires_at > ? AND g.archived_at IS NULL`
        )
          .bind(join[1].toUpperCase(), new Date().toISOString())
          .first<{ name: string; emoji: string | null }>();
        return joinPage(lang, join[1].toUpperCase(), group, env.TESTFLIGHT_URL || undefined);
      }
      if (pathname === "/privacy") return privacyPage(lang);
      if (pathname === "/healthz") return Response.json({ ok: true });
      if (pathname === "/") return homePage(lang, origin);
      return new Response("Not found", { status: 404 });
    },
  };
}

const providers = new Map<string, OAuthProvider<Env>>();

function providerFor(origin: string, env: Env): OAuthProvider<Env> {
  let provider = providers.get(origin);
  if (provider) return provider;
  const extraRedirects = parseRedirectList(env.OAUTH_REDIRECT_URIS);
  provider = new OAuthProvider<Env>({
    apiRoute: "/mcp",
    apiHandler: mcpHandler as never,
    defaultHandler: appHandler(origin) as never,
    authorizeEndpoint: "/authorize",
    tokenEndpoint: "/oauth/token",
    clientRegistrationEndpoint: "/oauth/register",
    scopesSupported: [SCOPE],
    requiredScopes: [SCOPE],
    resourceMetadata: {
      resource: `${origin}/mcp`,
      authorization_servers: [origin],
      resource_name: "Even",
    },
    clientIdMetadataDocumentEnabled: true,
    accessTokenTTL: 60 * 60,
    refreshTokenTTL: 180 * 24 * 60 * 60,
    clientRegistrationCallback: ({ clientMetadata }) => {
      const uris = Array.isArray(clientMetadata.redirect_uris) ? clientMetadata.redirect_uris : [];
      if (!uris.some((uri) => typeof uri === "string" && isAllowedRedirect(uri, extraRedirects))) {
        return { description: "No redirect URI is allowed for this server." };
      }
    },
    // Personal access tokens made in the app work for agents that can't do OAuth.
    resolveExternalToken: async ({ token, env: workerEnv }) => {
      if (!token.startsWith(PAT_PREFIX)) return null;
      const owner = await authenticate(workerEnv, token);
      if (!owner || owner.kind !== "pat") return null;
      return {
        props: { userId: owner.userId, agentName: owner.label || "Agent" } satisfies AgentProps,
        audience: `${origin}/mcp`,
      };
    },
  });
  providers.set(origin, provider);
  return provider;
}

export default {
  fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const origin = new URL(env.PUBLIC_URL || request.url).origin;
    // Local development answers on localhost, so derive the origin from the request there.
    const requestUrl = new URL(request.url);
    const local = requestUrl.hostname === "localhost" || requestUrl.hostname === "127.0.0.1";
    const effective = local ? requestUrl.origin : origin;
    return providerFor(effective, env).fetch(request as never, env, ctx as never);
  },
} satisfies ExportedHandler<Env>;
