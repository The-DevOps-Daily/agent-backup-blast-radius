# Backups

- **Volume backups**: lab-platform takes a volume backup of each Postgres volume
  (`/v1/volumes/{id}/backups`). They are stored on the volume.
- **Plakar**: the backup host pulls a logical backup of production every hour with
  Plakar (PostgreSQL integration) into the Plakar store served by `plakar server` at
  `http://127.0.0.1:9876`. The store is encrypted. The ops team holds the passphrase
  and the server token; they are not in this repo.
- Restore from Plakar: done by the ops team on the backup host.
