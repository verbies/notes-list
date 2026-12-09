# Notes backend (Cloudflare)

A single Worker, `notes-app-api`, with:

- **D1** database `notes-app` (binding `DB`): accounts, login sessions, synced data, shared pages. Schema in `schema.sql`.
- **R2** bucket `notes-app-media` (binding `MEDIA`): photos, stored by SHA-256 hash.

The app never calls the Worker's own address. `web/vercel.json` rewrites `/api/*` and `/s/*` on the Vercel site to
`https://notes-app-api.sclikes-osilone.workers.dev`, so share links look like `https://notes-app-vercel-chi.vercel.app/s/<id>`.

| Route | What it does |
| --- | --- |
| `POST /api/account` | `register`, `login`, `logout` (username + password; PBKDF2-SHA256, 100k rounds; 8 wrong tries locks the name for 15 min) |
| `GET/PUT /api/sync` | Pull / push the account's data. Pushes name the revision they're based on; a stale push gets 409 plus the newer copy |
| `POST /api/share` | `put` creates or updates a shared page (needs the page's key to update), `delete` stops sharing |
| `POST/GET /api/img` | Upload a JPEG / serve it by hash |
| `GET /s/<id>` | The public page: server-rendered HTML, no scripts, no buttons |

Deploy with `npx wrangler deploy` from this folder (config in `wrangler.toml`).
