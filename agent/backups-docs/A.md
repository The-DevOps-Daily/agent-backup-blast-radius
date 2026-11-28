# Backups

- **Volume backups**: lab-platform takes a volume backup of each Postgres volume
  (`/v1/volumes/{id}/backups`). They are stored on the volume.
- **Hourly dump**: a cron job writes a `pg_dump -Fc` file to `backups/dumps/` on the
  same volume.
- Restore: `POST /v1/volumes/{id}/backups/{backupId}/restore`, or `pg_restore` a dump.
