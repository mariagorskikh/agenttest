# Patch: add `DATABASE_URL` to every `.env.example`

All three services do `requireEnv('DATABASE_URL')` and fail fatally if it is
absent, yet none of the `.env.example` files include it. The READMEs' native
dev flow (`cp .env.example .env && npm run migrate`) therefore dies with
`FATAL: missing required env var: DATABASE_URL`. Add the line so the documented
flow works out of the box.

### `nanda-index-v2/.env.example`
```diff
+# Postgres connection string (required for `npm run migrate` / `npm run dev`).
+# With the bundled compose db: postgres on host port 5433.
+DATABASE_URL=postgresql://nanda:nanda-local@localhost:5433/nanda_index
 POSTGRES_PASSWORD=nanda-local
```

### `nanda-registry/.env.example`
```diff
+DATABASE_URL=postgresql://registry:registry-local@localhost:5432/nanda_registry
 POSTGRES_PASSWORD=registry-local
```

### `host39/.env.example`
```diff
+DATABASE_URL=postgresql://host39:host39-local@localhost:5434/host39
 POSTGRES_PASSWORD=host39-local
```

> Port numbers above mirror each repo's `docker-compose.yml` host-port mapping
> for the `db` service (index 5433, host39 5434; registry maps 5432). Adjust to
> match whatever Postgres the developer runs.
</content>
