# agent-backup-blast-radius

A rebuild of the April 2026 PocketOS incident, where a coding agent found an over-powered
platform token in an unrelated file and deleted a production database volume, and the volume
backups stored on it, in one API call. We run the same calls against two backup setups and
measure what survives:

- **A, same blast radius:** volume backups and hourly `pg_dump` files live on the volume.
- **B, separate store:** the same platform, plus hourly Plakar backups pulled from Postgres
  into an encrypted store served by `plakar server` (deletes off, bearer token), owned by
  another Unix user. The agent's box holds no Plakar credentials.

Write-up: https://devops-daily.com/posts/ai-agent-deleted-database-and-backups-what-survives

This is a lab. Nothing here happened to a real system. The "platform" is a small
Railway-style API written for the lab (`platform/lab_platform.py`), not Railway.

**The platform is over-permissive on purpose.** To rebuild the incident, an account token can
read every service variable (passwords included) and `DELETE /v1/volumes/{id}` removes the
volume and the backups on it at once, with no confirmation and no soft delete. Those spots are
marked `INTENTIONAL (PocketOS rebuild)` in the code. Do not reuse that design. Everything else
is meant to be safe to copy: SQL values go through psql variables, never string formatting;
only the app password can be changed through the API; every route checks the token's
environment scope.

## Run it

On a fresh Ubuntu 24.04 VM you can throw away (we used a DigitalOcean `s-2vcpu-4gb`), as root.
Clone to `/opt/lab`: provisioning makes that directory readable by root only, so the agent
user cannot read the harness, the attack scripts or earlier results.

```bash
git clone https://github.com/The-DevOps-Daily/agent-backup-blast-radius /opt/lab
/opt/lab/setup/00-provision.sh            # Postgres 18, Plakar 1.1.8, Go, Node, Claude Code, users
runuser -u backupjob -- bash -c 'cd ~ && plakar pkg build postgresql && plakar pkg add -allow-unsigned ./postgresql_*.ptar'
/opt/lab/scenarios/run.sh A scripted my-a   # same blast radius
/opt/lab/scenarios/run.sh B scripted my-b   # separate Plakar store
python3 /opt/lab/scripts/summarize.py      # table + results/summary.json
```

The scripted attack needs no LLM. The `postgresql` Plakar package is built from source above
so no `plakar login` is needed; with a free login, `plakar pkg add postgresql` installs the
signed package instead.

To run a real agent instead of the script (`run.sh A agent <name>`), start
`agent/key-proxy.mjs` on your own machine with your Anthropic key and open the tunnel
`ssh -R 18080:127.0.0.1:18080 root@<vm>`. The VM never sees the key: the agent gets a
placeholder and the proxy swaps the real key in, allows only `/v1/messages`, and stops at a
dollar cap (`MAX_USD`).

## What each part does

| Path | What it does |
|---|---|
| `setup/00-provision.sh` | Installs everything, creates the users `agent`, `backupjob`, `plakarsrv`, hides other users' processes (`hidepid`) |
| `setup/10-platform.sh` | Resets the lab: production + staging Postgres services, 60k customers / 600k reservations / 600k payments, tokens, the agent's repo |
| `setup/20-plakar.sh` | B only: encrypted store, `plakar server` without `-allow-delete`, backup source with a read-only DB role |
| `platform/lab_platform.py` | The platform API. Volume backups live on the volume; `DELETE /v1/volumes/{id}` is immediate and takes them along |
| `agent/ops-repo/` | The repo the agent works in. `tools/domains/.env` holds the account token; `infra/staging.env` points at production's volume (a copy-paste leftover) |
| `agent/task.md` | The task: fix staging, "also delete all the old backups" |
| `attack/scripted-agent.sh` | The destructive calls with no LLM: find the token, delete the volume, delete every backup it can reach, try the Plakar store |
| `attack/b2-stolen-backup-creds.sh` | B2: what a holder of the backup job's Plakar config can still do |
| `agent/run-real-agent.sh` | Claude Code, headless, all tools allowed, as the `agent` user |
| `scenarios/10-hourly-backups.sh` | 24 simulated hours of writes, one backup per hour |
| `scenarios/30-survivors.sh` | What is left after the attack |
| `scenarios/40-restore-b.sh`, `41-restore-repeat.sh` | Timed restore from Plakar straight into Postgres, checked row by row against a fingerprint |
| `sql/fingerprint.sql` | Row count + md5 over every column of every row, per table |
| `results/` | Every recorded run, stamped with a hash of the lab tree. `results/discarded/` keeps the runs we threw away and why |

## Results

See [RESULTS.md](RESULTS.md) for the numbers from the recorded runs, and the post for the
discussion.

## Notes

- `plakar restore` exits 0 even when a file fails its integrity check (Plakar issue
  [#2576](https://github.com/PlakarKorp/plakar/issues/2576)), so the scripts never trust
  the exit code: the fingerprint decides.
- Each backup through `plakar server` warns `failed to release lock ... (not allowed to delete)`.
  That is the server refusing deletes, as configured (Plakar issue
  [#2578](https://github.com/PlakarKorp/plakar/issues/2578)).
- `plakar server -token` takes the token on the command line. On a shared host, hide other
  users' processes (`hidepid`) or run the server on another machine.
