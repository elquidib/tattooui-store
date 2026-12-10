# Production migration history recovery

Recovered on 2026-12-10 from the live Supabase project's `supabase_migrations.schema_migrations` ledger.

## What was restored

- Production ledger entries: **81**.
- Original SQL statements retained in the ledger: **81 of 81**.
- Canonical files restored under `supabase/migrations/`: **81**.
- Previous repository migration files preserved under `supabase/migrations-archive/2026-12-10-pre-ledger-recovery/`: **47**.

Each restored file uses the exact production `version`, `name`, and stored `statements` value. This replaces guessed or timestamp-shifted copies as the canonical replay history.

## Important

- This recovery changes GitHub repository files only. It does **not** apply migrations, modify production tables, alter orders, or change the production migration ledger.
- The archive folder is deliberately outside `supabase/migrations/`, so Supabase CLI does not replay those superseded repository copies.
- `supabase/production-migration-ledger-2026-12-10.txt` is the snapshot manifest used by CI to ensure all 81 production migrations remain present.
- Do not edit a historical migration after it has been applied. Add new changes as a new timestamped migration.
- The old product-variation PR contained an expanded historical file with an obsolete COD function body. The production ledger's actual `add_product_variations` migration is restored instead; the stale PR is not merged by this recovery.
