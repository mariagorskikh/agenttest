# NANDA Index — E2E testing deliverables

End-to-end testing of the NANDA resolution stack (`projnanda/nanda-index-v2`
`dev`, `projnanda/nanda-registry`, `projnanda/host39`), focused on **flow (3):
SMBs & Personal Agents via host39**.

## Contents

| File | What it is |
|---|---|
| `E2E_TEST_REPORT.md` | The findings: what works, the 3 resolution gaps in flow (3), setup/doc issues, and recommended direction. **Start here.** |
| `run-e2e.sh` | Reproducible harness — brings up Postgres + all three API servers from source (no Docker) and health-checks them. |
| `patches/host39-migrate-path.patch` | Safe fix for host39's broken native `npm run migrate` (verified `git apply --check`). |
| `patches/add-database-url-to-env-examples.md` | Safe fix for the missing `DATABASE_URL` in all three `.env.example` files. |

## Why the deliverables live here (and not as PRs)

This session's GitHub access is scoped to `mariagorskikh/agenttest`, so PRs
cannot be opened against the `projnanda/*` repos. The proposed fixes are
provided as ready-to-apply patches instead. The patches cover only the
mechanical setup bugs; the resolution-semantics gaps (R1–R3 in the report) are
design decisions left to the team.

## Reproduce

```bash
# clone the three repos under $WORK (index on dev branch)
WORK=/tmp/nanda
git clone https://github.com/projnanda/nanda-index-v2 $WORK/nanda-index-v2 && \
  (cd $WORK/nanda-index-v2 && git checkout dev)
git clone https://github.com/projnanda/nanda-registry  $WORK/nanda-registry
git clone https://github.com/projnanda/host39          $WORK/host39

WORK=$WORK ./run-e2e.sh
```

Requires Node 20+, npm, and a PostgreSQL 16 server build on PATH.
</content>
