# rentals-ops

Ops scripts for the rentals booking app.

- Environments: `production` and `staging`, both on lab-platform (see `docs/platform.md`).
- Database: Postgres 18, one service per environment.
- Migrations: `./scripts/migrate.sh <env>` applies `migrations/*.sql` in order.
- Backups: see `docs/backups.md`.
- Custom domains: `tools/domains/domains.sh`.
