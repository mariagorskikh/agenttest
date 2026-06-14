# NANDA Index — End-to-End Resolution Test Report

**Date:** 2026-06-14
**Scope requested:** Set up the NANDA stack from scratch, verify the resolution
flow works end-to-end, check that documentation is clean/complete, and note
confusing / usability issues. Focus: **flow (3) — SMBs & Personal Agents via
host39**. (Enterprise / AI Catalog via `nanda-registry` is "done, do not touch"
— tested read-only here only as the reference contract.)

**Repos under test** (`dev` branch where it exists):

| Repo | Branch | Role in resolution |
|---|---|---|
| `projnanda/nanda-index-v2` | `dev` (`84cf4c6`) | Hop 1 — resolve locator → registry/record URL |
| `projnanda/nanda-registry` | `main` (`ac38533`) | Hop 2 — registry → agent facts URL (enterprise path) |
| `projnanda/host39` | `main` | Hosts A2A agent cards for SMBs / personal agents |

> **How this was run.** PRs cannot be opened against the `projnanda/*` repos
> from this environment (the GitHub integration is scoped to
> `mariagorskikh/agenttest` only), and the Google Docs linked in the brief are
> access-gated, so the spec sections 5–7 / "Demo Suggestions" could not be read.
> Everything below is from running the code. The reproducible harness is
> `nanda-e2e/run-e2e.sh`; suggested fixes are in `nanda-e2e/patches/`.

---

## TL;DR

* **The stack builds and runs.** All three API servers come up healthy; index
  test suite **81/81 green**, registry **27/27 green**.
* **The enterprise path resolves end-to-end** (index → registry → facts URL),
  exactly as the index README describes. ✅
* **Flow (3) — the host39 SMB/personal path — does NOT resolve end-to-end
  through the index.** Three independent breaks (R1–R3 below). This is the
  "polishing" the brief anticipated.
* **Setup friction:** `docker compose up` (the documented quick-start) is
  blocked by a Docker Hub pull-rate limit in a sandbox; the *native* dev path
  in the READMEs is broken in a few concrete ways (G1, G2, H1).
* **host39 has zero automated tests**, unlike the other two services.

---

## What was verified working ✅

### Enterprise 3-hop resolution (reference contract)

```
HOP 1  GET :3001/api/v1/resolve?locator=urn:ai:nasiko.com:ankit
       → index_record.registry_url = http://localhost:3002
         identifier               = ankit
HOP 2  GET http://localhost:3002/agents/ankit          (registry_url + /agents/<id>)
       → { url: "https://nasiko.com/agents/ankit.json" }   content-type application/json
HOP 3  GET https://nasiko.com/agents/ankit.json
       → HTTP 308  (real domain reachable)
```

Index registration → email verification (SMTP=log) → `status: active` →
`resolve` all behaved correctly. `nanda-registry` correctly implements the
hop-2 contract the index README assumes: `GET <registry_url>/agents/<identifier>`
returns a CatalogEntry carrying the facts `url`.

### host39 CRUD (in isolation)

Register (personal **and** domain identities) → `POST /cards` → public card at
`/personal/<email>/<slug>.json` and `/<domain>/<slug>.json` → catalog at
`/.well-known/ai-catalog.json`. All worked. Cards are correctly emitted as A2A
cards with `_meta.identifier`, `_meta.publicUrl`, `_meta.hostedBy`.

---

## Resolution gaps — flow (3), host39 → index (the core finding)

The brief's flow (3) is: *register at host39 → receive a URL → submit that URL
to the index → resolvers walk index → host39 card → agent runtime.* Walking
that path, **the index cannot resolve a host39-hosted agent**, for three
compounding reasons:

### R1 — Identifier format mismatch (index rejects host39 locators) · **High**

host39 mints identifiers with multiple colons and an extra namespace segment:

```
personal:  urn:ai:email:john@example.com:agent:assistant
domain:    urn:ai:domain:moonbakery.com:agent:orders
```

The index locator parser (`server/src/lib/locatorParser.ts`) requires
`urn:<nid>:<domain>:<identifier>` and **explicitly rejects colons in the
identifier**. Feeding it a host39 identifier:

```
GET :3001/api/v1/resolve?locator=urn:ai:email:john@example.com:agent:assistant
→ 400 {"error":"invalid_locator",
       "detail":"identifier \"john@example.com:agent:assistant\" must not contain colons"}
```

So a host39 identifier is **not a valid index locator at all**. The two systems
disagree on the URN grammar.

### R2 — Hop-2 path mismatch (index says `/agents/<id>`, host39 serves `/<domain>/<slug>.json`) · **High**

Even using the index's own grammar (`urn:ai:moonbakery.com:orders`) and pointing
the org's `registry_url` at host39, hop 2 fails. The index README documents hop 2
as `GET <registry_url>/agents/<identifier>`, but host39 has no such route:

```
HOP 2 (index convention):  GET http://localhost:3010/moonbakery.com/agents/orders → 404
HOP 2 (host39 actual):     GET http://localhost:3010/moonbakery.com/orders.json   → 200
```

host39 does not expose a registry-compatible `/agents/<id>` endpoint, so the
index's resolver and host39's URL scheme don't meet.

### R3 — Personal (email) identities have no domain to resolve on · **High**

The index resolver (`server/src/services/resolution.ts`) keys on `domain`
(falling back to an `org_id` slug *derived from the domain*). Migration `008`
correctly made `domain` nullable so personal users can register — but resolution
was not updated to match. A personal agent has **no domain**, so even after it is
registered and activated in the index there is no key to resolve it by. The
registration succeeds and then becomes unreachable:

```
POST :3001/api/v1/orgs  {... "domain": null, registry_url: <host39 card url> ...}
→ 200  status:"pending"   (domain: null)
# …no locator can ever resolve back to this record.
```

### R-context — "submit the host39 URL to the index" has no clean field

The index org record models a `registry_url` (a registry **base**, used as
`registry_url + /agents/<id>`). The AI-Catalog migration (`006`) added
`identifier`, `media_type`, `publisher`, `catalog_metadata`, `entry_data` and
made `registry_url` nullable — the schema is clearly being readied for hosting a
catalog entry directly — but the **resolver was not updated to return/serve that
entry**. Storing the full `…/orders.json` card URL in `registry_url` "works" for
storage but then the documented hop-2 (`+ /agents/<id>`) corrupts it. There is no
resolved path that returns the host39 card URL to a caller.

**Net:** flow (3) is wired at the edges (host39 CRUD ✅, index schema ready ✅)
but the **index resolution layer doesn't yet bridge to host39**. Recommended
direction below.

---

## Setup / dev-experience issues

### G1 — `.env.example` is missing `DATABASE_URL` in all three repos · **Med**

`server/src/config` does `requireEnv('DATABASE_URL')` (fatal if absent), and the
READMEs' "Local development without Docker" sections say `cp .env.example .env`
then `npm run migrate`. But none of the three `.env.example` files contain
`DATABASE_URL`, so the documented native flow dies immediately with
`FATAL: missing required env var: DATABASE_URL`. (Docker Compose injects it via
service env, so the Docker path hides the gap.) Fix: add a commented
`DATABASE_URL=` line to each `.env.example`. See `patches/`.

### G2 — `npm start` doesn't load `.env` · **Low**

`dev` and `migrate` use `tsx --env-file=.env`, but `start` is bare
`node dist/server.js`. Running the built server natively therefore needs the env
exported manually (`set -a; . ./.env; set +a`). Fine under Docker; surprising
locally. Worth a one-line README note or a `--env-file=.env` on `start`.

### H1 — host39 `npm run migrate` is broken in the native dev flow · **High (blocks setup)**

`host39/server/src/db/migrate.ts` resolves migrations at
`path.resolve(process.cwd(), 'db/migrations')`, but the `.sql` files live in
`src/db/migrations`. The Dockerfile masks this (`COPY src/db/migrations
./db/migrations`), so Docker works — but the README's documented
`cd server && npm run migrate` fails with `ENOENT … server/db/migrations`.
Fix: resolve relative to the source dir (or check `src/db/migrations` as a
fallback). See `patches/host39-migrate-path.patch`.

### G3 — index `demo:seed` / `demo:run` scripts reference missing files · **Low**

`package.json` defines `demo:seed`→`scripts/seed-demo.ts` and
`demo:run`→`scripts/demo-flow.ts`, but `server/scripts/` does not exist on `dev`.
These commands fail with MODULE_NOT_FOUND. They aren't referenced by the README,
so impact is low — but if the demo flow is meant for the showcase, the scripts
need to land on `dev` (they may currently exist only on another branch).

### T1 — host39 has no test suite · **Med**

`nanda-index-v2` (81 tests) and `nanda-registry` (27 tests) have solid Vitest
coverage. `host39/server` has no `tests/` dir and no `test` script — the very
service that's the focus of flow (3) is the only one with zero automated tests.

---

## Documentation review

The three READMEs are genuinely good — clear resolution diagrams, full env-var
and API tables, DB schemas. Concrete gaps to clean up:

1. **All three:** "Local development without Docker" is not runnable as written
   (G1 missing `DATABASE_URL`; H1 broken migrate path for host39). Either fix
   the underlying issues or update the steps.
2. **host39 README** advertises a `/<domain>/<slug>.json` + `/personal/<email>/…`
   scheme that is **incompatible with the index README's** hop-2
   `/agents/<identifier>` convention (R2). The two READMEs describe the same
   "resolution flow" diagram but the host39 path can't actually satisfy it. The
   docs should state how a host39-hosted agent is meant to be submitted to and
   resolved by the index (today that path doesn't exist — see R1–R3).
3. **Index README** still frames every record as having a `registry_url` and a
   `domain`, but migrations 006/008 made both optional to support catalog-entry
   and personal identities. The README's resolution section is now behind the
   schema.
4. Note the `docker compose` quick-start's dependency on Docker Hub image pulls
   (rate-limited in sandboxes); a one-line "if you hit pull limits, see native
   dev" pointer would help.

---

## Recommended direction for flow (3)

Two coherent ways to actually close R1–R3 (a design decision for the team — I
did not patch resolution semantics, only the safe setup bugs):

* **Option A — host39 speaks the index's contract.** host39 mints
  index-compatible locators (`urn:ai:<domain>:<slug>`) and exposes a
  registry-style `GET /agents/<slug>` (or `/<domain>/agents/<slug>`) returning
  the AI-Catalog entry. Then host39 *is* a registry from the index's point of
  view and the existing resolver works unchanged. Doesn't cover personal
  (no-domain) identities.

* **Option B — index resolves host39 records directly.** Add a resolution mode
  that (a) accepts the richer host39 URN grammar (email/domain namespaces,
  colon-bearing identifiers), (b) resolves personal identities by identifier
  rather than domain, and (c) returns the stored host39 card URL as the hop-2
  target directly (no `/agents/<id>` suffixing). The schema (006/008) is already
  staged for this; the resolver and locator parser are what need the work.

Option B matches the "submit the host39 URL to the index" story in the brief
most directly.

---

## Evidence appendix — test run summary

| Check | Result |
|---|---|
| Index build + migrate (8 migrations) | ✅ |
| Registry build + migrate (3 migrations) | ✅ |
| host39 build + migrate (after H1 workaround) | ✅ |
| Index `/health`, Registry `/health`, host39 `/health` | ✅ all `ok` |
| Index Vitest | ✅ 81/81 |
| Registry Vitest | ✅ 27/27 |
| host39 Vitest | ⚠️ no suite |
| Enterprise 3-hop resolve | ✅ end-to-end |
| host39 personal locator → index resolve | ❌ R1 (invalid_locator) |
| host39 domain card via index hop-2 convention | ❌ R2 (404) |
| Personal identity resolvable in index | ❌ R3 (no domain key) |
</content>
