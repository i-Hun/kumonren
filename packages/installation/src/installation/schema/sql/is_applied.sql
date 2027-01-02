-- `scripts/migrate.sh` keeps the ledger and answers from it.
select public.migration_applied($1) as applied;
