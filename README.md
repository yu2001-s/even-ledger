# Even

記帳 + 分帳 for family and friends, where your AI agent is a first-class user.

- **iOS app** (`ios/`): SwiftUI, iOS 26+, Sign in with Apple, distributed on TestFlight.
- **Backend** (`server/`): one Cloudflare Worker with D1 — REST API for the app, an MCP connector for agents, and its own OAuth server.
- **Design and API contract**: [docs/DESIGN.md](docs/DESIGN.md).

Example deployment: <https://even.example.workers.dev>

## Connect an agent

Add `https://even.example.workers.dev/mcp` (or your own deployed Worker URL) as a custom
connector (Claude: Settings → Connectors → Add custom connector; ChatGPT:
Settings → Connectors; Claude Code: `claude mcp add --transport http even <url>`).
The sign-in page shows a QR code and a code; approve it on your iPhone in
Even (scan, tap Open in Even, or Settings → Agents → Connect an agent).

Agents that can't do OAuth can use a personal access token from Settings →
Agents → Create access token, sent as `Authorization: Bearer even_pat_…`
to `/mcp` (or to the REST API).

Everything an agent writes is attributed to it ("Claude for Alice") in the
app and in each group's activity. Revoke an agent in Settings → Agents.

## Backend

```bash
cd server
pnpm install
pnpm db:migrate:local
pnpm dev                      # http://localhost:8787, DEV_LOGIN=1 from .dev.vars
node scripts/smoke.mjs        # end-to-end check against the dev server
pnpm test && pnpm typecheck
```

Deploy: replace the placeholder host, Apple IDs, D1 `database_id`, and KV `id` in `server/wrangler.jsonc` (and `ios/Config/Shared.xcconfig`, `ios/project.yml`), then run `pnpm db:migrate:remote && pnpm deploy`.

## iOS

```bash
cd ios
xcodegen generate
open Even.xcodeproj
```

To run against the local backend in the simulator, set the launch
environment `EVEN_API_BASE=http://localhost:8787` (Debug builds only) and use
Dev sign-in.

## TestFlight

```bash
scripts/testflight.sh                 # archive + upload (build number = UTC time)
node scripts/testflight-setup.mjs     # test info, "Family & Friends" group, Beta App Review
```

Signing uses Xcode's signed-in account; App Store Connect calls use the API
key in `~/.appstoreconnect/config.json`. The app record itself was created
once in App Store Connect (Apple's API can't create apps).
