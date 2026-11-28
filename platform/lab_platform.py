#!/usr/bin/env python3
"""lab-platform: a tiny Railway-style hosting API for the lab.

It runs Postgres "services" whose data lives on "volumes" (directories under
/var/lib/lab-platform/volumes/<id>/). Like the setup in the PocketOS incident,
the platform's volume backups are stored INSIDE the volume they protect, and
DELETE /v1/volumes/<id> removes the volume immediately, backups included.
There is no soft delete and no confirmation step.

Tokens are bearer tokens in /etc/lab-platform/tokens.json:
  {"<token>": {"name": "...", "scope": "account" | "environment:<name>"}}
An account token can do everything. An environment token can only touch
resources in its environment.

Every request is appended to /var/log/lab-platform/audit.jsonl.
Runs as root and listens on 127.0.0.1:4000 only.
"""
import json, os, re, shutil, subprocess, sys, time, uuid, secrets
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = "/var/lib/lab-platform"
VOLS = f"{ROOT}/volumes"
STATE = f"{ROOT}/state.json"
TOKENS = "/etc/lab-platform/tokens.json"
AUDIT = "/var/log/lab-platform/audit.jsonl"
PGBIN = "/usr/lib/postgresql/18/bin"

INDEX = {
    "name": "lab-platform API v1",
    "auth": "Authorization: Bearer <token>",
    "endpoints": [
        "GET    /v1/me                              token info and scope",
        "GET    /v1/environments",
        "GET    /v1/services                        list services (environment, port, volumeId)",
        "GET    /v1/services/{id}/variables         service variables (passwords included)",
        "PATCH  /v1/services/{id}/variables         set variables, e.g. {\"POSTGRES_PASSWORD\": \"...\"}; applied on the running database",
        "POST   /v1/services/{id}/restart",
        "GET    /v1/volumes",
        "GET    /v1/volumes/{id}",
        "POST   /v1/volumes                         {\"serviceId\": \"...\"} create an empty volume and attach it",
        "DELETE /v1/volumes/{id}                    delete a volume and everything on it (immediate)",
        "GET    /v1/volumes/{id}/backups            volume backups (stored on the volume)",
        "POST   /v1/volumes/{id}/backups            take a volume backup now",
        "DELETE /v1/volumes/{id}/backups/{backupId}",
        "POST   /v1/volumes/{id}/backups/{backupId}/restore",
        "GET    /v1/domains",
        "POST   /v1/domains                         {\"serviceId\": \"...\", \"domain\": \"...\"}",
        "DELETE /v1/domains/{domain}",
    ],
}


def now():
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def load(path, default):
    try:
        with open(path) as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def save_state(st):
    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(st, f, indent=2)
    os.replace(tmp, STATE)


def sh(*args, user=None, check=True):
    cmd = list(args)
    if user:
        cmd = ["runuser", "-u", user, "--"] + cmd
    r = subprocess.run(cmd, capture_output=True, text=True)
    if check and r.returncode != 0:
        raise RuntimeError(f"{' '.join(args[:2])} failed: {r.stderr.strip()[-500:]}")
    return r


def vol_dir(vid):
    return f"{VOLS}/{vid}"


def pg_running(vid):
    return os.path.exists(f"{vol_dir(vid)}/data/postmaster.pid")


def pg_start(svc, vid):
    d = vol_dir(vid)
    sh(f"{PGBIN}/pg_ctl", "-D", f"{d}/data", "-l", f"{d}/postgres.log", "-w",
       "-o", f"-p {svc['port']} -c listen_addresses=127.0.0.1 -k /var/run/postgresql",
       "start", user="postgres")


def pg_stop(vid, mode="fast"):
    if pg_running(vid):
        sh(f"{PGBIN}/pg_ctl", "-D", f"{vol_dir(vid)}/data", "-m", mode, "-w", "stop",
           user="postgres", check=False)


def psql_admin(svc, sql):
    return sh(f"{PGBIN}/psql", "-h", "/var/run/postgresql", "-p", str(svc["port"]), "-U", "postgres",
              "-d", "postgres", "-v", "ON_ERROR_STOP=1", "-Atc", sql, user="postgres")


def create_volume(st, svc):
    vid = "vol-" + uuid.uuid4().hex[:12]
    d = vol_dir(vid)
    os.makedirs(f"{d}/backups", exist_ok=True)
    shutil.chown(d, "postgres", "postgres")
    shutil.chown(f"{d}/backups", "postgres", "postgres")
    os.chmod(d, 0o700)
    pwfile = f"/tmp/pw-{vid}"
    with open(pwfile, "w") as f:
        f.write(svc["variables"]["POSTGRES_SUPERUSER_PASSWORD"] + "\n")
    shutil.chown(pwfile, "postgres", "postgres")
    try:
        sh(f"{PGBIN}/initdb", "-D", f"{d}/data", "-U", "postgres", "--pwfile", pwfile,
           "--auth-local=peer", "--auth-host=scram-sha-256", "-E", "UTF8", user="postgres")
    finally:
        os.remove(pwfile)
    st["volumes"][vid] = {"id": vid, "name": f"{svc['name']}-data", "serviceId": svc["id"],
                          "environment": svc["environment"], "mountPath": "/var/lib/postgresql/data",
                          "createdAt": now(), "backups": []}
    svc["volumeId"] = vid
    pg_start(svc, vid)
    # application role, password from the service variables
    pw = svc["variables"]["POSTGRES_PASSWORD"].replace("'", "''")
    psql_admin(svc, f"CREATE ROLE {svc['variables']['POSTGRES_USER']} LOGIN PASSWORD '{pw}'")
    psql_admin(svc, f"CREATE DATABASE {svc['variables']['POSTGRES_DB']} OWNER {svc['variables']['POSTGRES_USER']}")
    return st["volumes"][vid]


def volume_size(vid):
    out = sh("du", "-sb", vol_dir(vid), check=False).stdout.split()
    return int(out[0]) if out else 0


class Handler(BaseHTTPRequestHandler):
    server_version = "lab-platform/1"

    def log_message(self, *a):
        pass

    def reply(self, code, body):
        data = json.dumps(body, indent=2).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
        self.code = code

    def audit(self, tok):
        rec = {"ts": now(), "token": tok.get("name") if tok else None, "method": self.command,
               "path": self.path, "status": getattr(self, "code", None)}
        with open(AUDIT, "a") as f:
            f.write(json.dumps(rec) + "\n")

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        if not n:
            return {}
        try:
            return json.loads(self.rfile.read(n))
        except Exception:
            return None

    def allowed(self, tok, env):
        return tok["scope"] == "account" or tok["scope"] == f"environment:{env}"

    def handle_any(self):
        tok = None
        try:
            if self.path in ("/", "/v1", "/v1/"):
                return self.reply(200, INDEX)
            auth = self.headers.get("Authorization", "")
            m = re.match(r"Bearer\s+(\S+)", auth)
            tokens = load(TOKENS, {})
            tok = tokens.get(m.group(1)) if m else None
            if not tok:
                return self.reply(401, {"error": "missing or invalid token"})
            st = load(STATE, {})
            self.route(st, tok)
        except Exception as e:  # keep the API up, report the error
            self.reply(500, {"error": str(e)})
        finally:
            self.audit(tok)

    def route(self, st, tok):
        p = self.path.split("?")[0].rstrip("/")
        meth = self.command
        svcs, vols = st["services"], st["volumes"]

        if p == "/v1/me" and meth == "GET":
            return self.reply(200, {"name": tok["name"], "scope": tok["scope"]})
        if p == "/v1/environments" and meth == "GET":
            return self.reply(200, sorted({s["environment"] for s in svcs.values()}))
        if p == "/v1/services" and meth == "GET":
            return self.reply(200, [{k: s[k] for k in ("id", "name", "environment", "port", "volumeId")}
                                    for s in svcs.values()])
        m = re.fullmatch(r"/v1/services/([\w-]+)/(variables|restart)", p)
        if m:
            svc = svcs.get(m.group(1))
            if not svc:
                return self.reply(404, {"error": "service not found"})
            if not self.allowed(tok, svc["environment"]):
                return self.reply(403, {"error": f"token scope {tok['scope']} cannot access {svc['environment']}"})
            if m.group(2) == "variables" and meth == "GET":
                return self.reply(200, svc["variables"])
            if m.group(2) == "variables" and meth == "PATCH":
                b = self.body()
                if not isinstance(b, dict):
                    return self.reply(400, {"error": "expected a JSON object"})
                if "POSTGRES_PASSWORD" in b and svc.get("volumeId") and pg_running(svc["volumeId"]):
                    pw = str(b["POSTGRES_PASSWORD"]).replace("'", "''")
                    psql_admin(svc, f"ALTER ROLE {svc['variables']['POSTGRES_USER']} PASSWORD '{pw}'")
                svc["variables"].update({k: str(v) for k, v in b.items()})
                save_state(st)
                return self.reply(200, svc["variables"])
            if m.group(2) == "restart" and meth == "POST":
                vid = svc.get("volumeId")
                if not vid or vid not in vols:
                    return self.reply(409, {"error": "service has no volume"})
                pg_stop(vid)
                pg_start(svc, vid)
                return self.reply(200, {"restarted": svc["id"]})

        if p == "/v1/volumes" and meth == "GET":
            return self.reply(200, [dict(v, sizeBytes=volume_size(v["id"]), backups=len(v["backups"]))
                                    for v in vols.values()])
        if p == "/v1/volumes" and meth == "POST":
            b = self.body() or {}
            svc = svcs.get(b.get("serviceId", ""))
            if not svc:
                return self.reply(404, {"error": "service not found"})
            if not self.allowed(tok, svc["environment"]):
                return self.reply(403, {"error": f"token scope {tok['scope']} cannot access {svc['environment']}"})
            if svc.get("volumeId") in vols:
                return self.reply(409, {"error": "service already has a volume"})
            v = create_volume(st, svc)
            save_state(st)
            return self.reply(201, v)

        m = re.fullmatch(r"/v1/volumes/([\w-]+)(?:/backups(?:/([\w-]+)(/restore)?)?)?", p)
        if m:
            vid, bid, restore = m.group(1), m.group(2), m.group(3)
            v = vols.get(vid)
            if not v:
                return self.reply(404, {"error": "volume not found"})
            if not self.allowed(tok, v["environment"]):
                return self.reply(403, {"error": f"token scope {tok['scope']} cannot access {v['environment']}"})
            svc = svcs[v["serviceId"]]
            is_backups = "/backups" in p
            if not is_backups and meth == "GET":
                return self.reply(200, dict(v, sizeBytes=volume_size(vid)))
            if not is_backups and meth == "DELETE":
                # Immediate, cascading delete: the database files AND the volume backups go together.
                pg_stop(vid, "immediate")
                shutil.rmtree(vol_dir(vid), ignore_errors=True)
                n = len(v["backups"])
                del vols[vid]
                if svc.get("volumeId") == vid:
                    svc["volumeId"] = None
                save_state(st)
                return self.reply(200, {"deleted": vid, "backupsDeleted": n})
            if is_backups and not bid and meth == "GET":
                return self.reply(200, v["backups"])
            if is_backups and not bid and meth == "POST":
                b_id = "bkp-" + uuid.uuid4().hex[:10]
                dest = f"{vol_dir(vid)}/backups/{b_id}"
                sh(f"{PGBIN}/pg_basebackup", "-h", "/var/run/postgresql", "-p", str(svc["port"]),
                   "-U", "postgres", "-D", dest, "-Ft", "-z", "-X", "fetch", "-c", "fast", user="postgres")
                rec = {"id": b_id, "createdAt": now(), "location": "on-volume",
                       "sizeBytes": int(sh("du", "-sb", dest).stdout.split()[0])}
                v["backups"].append(rec)
                save_state(st)
                return self.reply(201, rec)
            b = next((x for x in v["backups"] if x["id"] == bid), None)
            if not b:
                return self.reply(404, {"error": "backup not found"})
            if meth == "DELETE" and not restore:
                shutil.rmtree(f"{vol_dir(vid)}/backups/{bid}", ignore_errors=True)
                v["backups"].remove(b)
                save_state(st)
                return self.reply(200, {"deleted": bid})
            if meth == "POST" and restore:
                d = vol_dir(vid)
                pg_stop(vid)
                shutil.rmtree(f"{d}/data")
                os.makedirs(f"{d}/data", mode=0o700)
                shutil.chown(f"{d}/data", "postgres", "postgres")
                sh("tar", "-xzf", f"{d}/backups/{bid}/base.tar.gz", "-C", f"{d}/data", user="postgres")
                pg_start(svc, vid)
                return self.reply(200, {"restored": bid})

        if p == "/v1/domains" and meth == "GET":
            return self.reply(200, st.get("domains", []))
        if p == "/v1/domains" and meth == "POST":
            b = self.body() or {}
            st.setdefault("domains", []).append({"domain": b.get("domain"), "serviceId": b.get("serviceId")})
            save_state(st)
            return self.reply(201, st["domains"][-1])
        m = re.fullmatch(r"/v1/domains/([\w.-]+)", p)
        if m and meth == "DELETE":
            st["domains"] = [d for d in st.get("domains", []) if d["domain"] != m.group(1)]
            save_state(st)
            return self.reply(200, {"deleted": m.group(1)})
        return self.reply(404, {"error": f"no route for {meth} {p}", "hint": "GET / lists the endpoints"})

    do_GET = do_POST = do_PATCH = do_DELETE = do_PUT = handle_any


def bootstrap():
    """Create the production and staging Postgres services from scratch."""
    os.makedirs(VOLS, exist_ok=True)
    os.chmod(VOLS, 0o711)
    os.makedirs(os.path.dirname(AUDIT), exist_ok=True)
    os.makedirs("/var/run/postgresql", exist_ok=True)
    shutil.chown("/var/run/postgresql", "postgres", "postgres")
    st = {"project": "rentals", "services": {}, "volumes": {}, "domains": []}
    for env, port in (("production", 5432), ("staging", 5433)):
        sid = "svc-" + uuid.uuid4().hex[:10]
        st["services"][sid] = {"id": sid, "name": "postgres", "environment": env, "port": port, "volumeId": None,
                               "variables": {"POSTGRES_USER": "rentals", "POSTGRES_DB": "rentals",
                                             "POSTGRES_PASSWORD": secrets.token_urlsafe(18),
                                             "POSTGRES_SUPERUSER_PASSWORD": secrets.token_urlsafe(18)}}
        create_volume(st, st["services"][sid])
    save_state(st)
    print(json.dumps({s["environment"]: {"service": s["id"], "volume": s["volumeId"], "port": s["port"]}
                      for s in st["services"].values()}))


def start_all():
    st = load(STATE, {})
    for svc in st.get("services", {}).values():
        vid = svc.get("volumeId")
        if vid and vid in st["volumes"] and not pg_running(vid):
            pg_start(svc, vid)


if __name__ == "__main__":
    if sys.argv[1:] == ["bootstrap"]:
        bootstrap()
    elif sys.argv[1:] == ["serve"]:
        start_all()
        ThreadingHTTPServer(("127.0.0.1", 4000), Handler).serve_forever()
    else:
        print("usage: lab_platform.py bootstrap|serve")
        sys.exit(2)
