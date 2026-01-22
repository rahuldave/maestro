# MVP Spec: Provisioner + Collector on Uncloud (Single-node Bootstrap, Manual Reconcile)

> **MVP focus:** two Go binaries, Uncloud as substrate, manual reconcile, minimal UI/API, Hetzner + DigitalOcean only.  
> **Operator runs only `provisioner`** (client mode). The client **proxies all commands** to the daemon over HTTPS.

---

## 1. Purpose (MVP only)

Build a small-surface-area system that:

1. **Bootstraps the first VM** and initializes an **Uncloud** cluster on it.
2. Runs (using `uc` )exactly **two Go binaries** (container images) deployed and managed by Uncloud:
   - `provisioner` (client + daemon modes). Client proxies `uc` commands to daemon (or implements them in daemon via api) which actually executes them. Same binary, different modes.
   - `collector` (node + central modes). Per node collectors send info to global collecor. Same binary, differnt modes.
3. Collects **node + container stats** from all joined nodes into a **central collector**.
4. Exposes a simple **UI + HTTP API** (hosted by `provisioner` in daemon mode) showing:
   - *Intent state* (what the user asked for, what VMs exist, join status)
   - *Actuality state* (what node collectors report to central collector: last seen, CPU/mem, per-container stats)
   - *Reconciliation status* and *manual actions* (no background auto-reconcile)
   - UI uses templates with simple tailwind styling

### Explicit non-goals (MVP)
- No scheduler/binpacking, no job/pipeline runner, no distributed storage.
- No automated scaling based on load.
- No IAM/RBAC or cloud IAM mapping (single admin token only).
- No HA (single bootstrap node only).

---

## 2. Uncloud usage model (what we assume and rely on)

We leverage Uncloud (`uc`) or its api for (for docs see references section at end):

- **Cluster bootstrap:** `uc machine init` creates the initial cluster/context.  
  Docs: `uc machine init`
- **Machine join:** `uc machine add` joins additional hosts via SSH.  
  Docs: `uc machine add`
- **Ingress + HTTPS:** Caddy is deployed as a global service on init.  
  Docs: “Managing Caddy”
- **Publishing services externally:** `uc run -p ...` or Compose `x-ports`.  
  Docs: `uc run` + publishing services
- **Placement constraints:** `uc run -m <machine>` or Compose `x-machines`.  
  Docs: `uc run` machine targeting and deploy to specific machines
- **Global services:** Compose `deploy.mode: global`.  
  Docs: deploy global services
- **Deploy from Compose:** `uc deploy`.  
  Docs: `uc deploy`
- **Scale replicated services:** `uc scale` (not required for MVP but allowed).  
  Docs: `uc scale`
- **Decentralized cluster state / no central orchestrator:** Uncloud machines sync state peer-to-peer.  
  (We add a minimal “intent UI + metrics receiver”, not a Kubernetes-like control plane.)

**Important operational reality (MVP):**
- Uncloud does not run a central reconcile controller. “Global services” (our collectors) do not automatically appear on newly joined machines without a deploy step; MVP handles this with **manual** “Deploy collectors” action.

---

## 3. System architecture (exactly two binaries)

### 3.1 `provisioner` (Go) — *client + daemon*
**Modes**
- `provisioner client` (default): operator CLI; **proxies all actions** to daemon via HTTPS, bootstraps first machine, must handle ssh keys for provisioner daemon in its database.
- `provisioner daemon`: runs in cluster; owns *intent DB* + UI/API; executes provider operations and `uc` commands, handles ssh keys for all other nodes in its database.

**Core idea**
- The only component that runs `uc` or its api is the **daemon** (except during bootstrap, where the bootstrap flow SSHs into the first machine and runs `uc machine init` *as part of provisioning*).
- The operator never needs `uc` or its api installed locally on their laptop, but it is need to share provisioning apis between the two in order to provison the "master" uc machine (so the provisioner binary will have it).

### 3.2 `collector` (Go) — *node + central*
**Modes**
- `collector node`: runs on every **joined** node except the first(central); scrapes local node + Docker stats; maintains local database, sends to central.
- `collector central`: runs on bootstrap node; receives reports; stores in global collector DB; serves read API to provisioner ui.

**Central collector is “actuality.”** Provisioner is “intent + actions + drift.”

---

## 4. Deployment topology (MVP)

### 4.1 Bootstrap node (first VM)
Deployed as Uncloud-managed services (containers):
- `collector-central` (replicated=1; pinned to bootstrap)
- `provisioner-daemon` (replicated=1; pinned to bootstrap; **published externally via HTTPS**)
- Uncloud-managed `caddy` (installed by `uc machine init`), this is a regular part of uncloud.

### 4.2 Every joined node
- `collector-node` deployed as a **global service** (`deploy.mode: global`)  
  > Manual “Deploy collectors” action required after machines join (MVP).

**No systemd in MVP:** all services run as Uncloud services once the cluster is initialized.

---

## 5. Bootstrap flow (operator runs ONLY `provisioner`)

### 5.1 Command
`provisioner bootstrap --provider hetzner|do [flags]`

`provisioner` can be aliased to `maestro prov` on the client.

### 5.2 Steps performed by `provisioner bootstrap`
1. **Create first VM** via provider API (MVP: Hetzner Cloud + DigitalOcean Droplets only).
2. Ensure SSH access (inject key during VM creation; required).
3. SSH into the VM and install prerequisites:
   - Docker
   - Uncloud `uc` CLI and prerequisites as needed (minimal install path)
4. **Initialize Uncloud cluster** by executing:
   - `uc machine init root@<bootstrap-ip> [flags]`
5. Use Uncloud to start the MVP “system stack” (pinned to bootstrap):
   - start `collector-central`
   - start `provisioner-daemon` and publish it via HTTPS ingress (Caddy) 
6. Print and persist:
   - `provisioner-daemon` URL
   - admin token
   - local client config (daemon_url, token)

**Why `uc machine init` is unavoidable:** it creates the initial cluster/context; joining others uses `uc machine add`, run by provisoner daemon.

---

## 6. Day-2 operations (MVP): manual reconcile only

### 6.1 Provision machines (provider-side only)
Example: `provisioner pool scale workers 10`

Daemon:
- creates 10 VMs via provider API
- stores them as `PROVISIONED_NOT_JOINED`
- UI shows drift: “provisioned but not joined to Uncloud”

### 6.2 Manual reconcile actions (UI buttons / API calls)
1. **Join to Uncloud**
   - provisioner daemon runs: `uc machine add root@<ip>`
   - updates machine state to `JOINED_UC`

2. **Deploy collectors globally**
   - provisioner daemon runs: `uc deploy` of a tiny Compose that defines `collector-node` as `deploy.mode: global` citeturn6view1turn7search0
   - collectors start on all joined nodes (including newly joined nodes after redeploy)

**No automatic reconciliation in MVP:** drift is computed and displayed; user explicitly triggers actions.

---

## 7. Provisioner: command proxy model (client → daemon)

### 7.1 Client config
Client stores:
- `daemon_url`
- `admin_token`

### 7.2 Transport and auth (MVP)
- HTTPS JSON API
- `Authorization: Bearer <admin-token>`
- No IAM/RBAC yet (explicitly deferred).

### 7.3 CLI surface (MVP)
All implemented as daemon API calls:

- `provisioner bootstrap ...`
- `provisioner status`
- `provisioner pools ls`
- `provisioner pool set workers --provider hetzner --region ... --size ...`
- `provisioner pool scale workers 10`
- `provisioner machines ls`
- `provisioner machines join <machine-id>`
- `provisioner collectors deploy`
- `provisioner ui open` (prints the published URL, maybe opens in browser)

---

## 8. Provider support (MVP): Hetzner + DigitalOcean only

### 8.1 Provider interface (required)
```go
type Provider interface {
  CreateVM(ctx context.Context, req CreateVMRequest) (VM, error)
  DeleteVM(ctx context.Context, id string) error
  GetVM(ctx context.Context, id string) (VM, error)
  ListVMs(ctx context.Context, filter VMFilter) ([]VM, error) // optional but useful
}
```

### 8.2 Minimal VM request
- name
- region
- instance_type
- ssh_public_key (or provider key ID)
- tags/labels: pool, role

**Bootstrap and workers use the same mechanism:** provider API creates VM + SSH key injection; daemon later joins via `uc machine add`.

---

## 9. Collector: what it does (node + central)

### 9.1 Node collector responsibilities (`collector node`)
Scrape and report:

**Node-level**
- CPU utilization (%)
- load averages (1/5/15)
- memory used/total
- disk used/total
- network RX/TX bytes

**Container-level**
- container id/name/image
- CPU %
- mem bytes
- net RX/TX bytes
- restart count (if available)

**Mechanism**
- Docker Engine API via mounted socket (`/var/run/docker.sock`)
- host metrics via `/proc`/cgroups (implementation detail)

**Reporting**
- interval: 15–60s configurable (default 30s)
- send snapshot to central over internal network

### 9.2 Central collector responsibilities (`collector central`)
- receive node snapshots
- persist latest snapshots + bounded history
- serve read-only API to provisioner-daemon (UI)

---

## 10. Collector protocol and API (included explicitly)

### 10.1 Node → central ingest endpoint (MVP)
- `POST /v1/report`
- JSON payload:
```json
{
  "cluster_id": "uuid",
  "node_id": "string",
  "node_name": "string",
  "ts_unix_ms": 0,
  "node": {
    "cpu_pct": 12.3,
    "load1": 0.42,
    "load5": 0.30,
    "load15": 0.25,
    "mem_used_bytes": 123456789,
    "mem_total_bytes": 987654321,
    "disk_used_bytes": 123,
    "disk_total_bytes": 456,
    "rx_bytes": 123,
    "tx_bytes": 456
  },
  "containers": [
    {
      "id": "…",
      "name": "…",
      "image": "…",
      "cpu_pct": 1.2,
      "mem_bytes": 345678,
      "rx_bytes": 12,
      "tx_bytes": 34,
      "restarts": 0
    }
  ]
}
```

### 10.2 Central collector read API (MVP)
- `GET /v1/snapshot` → latest state across nodes/containers
- `GET /v1/health` → node last-seen and “stale” flag
- `GET /v1/node/{node_id}` → latest for one node
- `GET /v1/timeseries?...` → optional (bounded recent history)

### 10.3 Retention model (bounded)
To keep SQLite viable:
- Always store **latest snapshot**
- Optional short history (ring buffer), e.g.:
  - 1-min rollups kept for 24h
  - raw snapshots kept for 30–60 minutes

---

## 11. Databases (MVP): provisioner intent DB + collector actuality DB

### 11.1 Provisioner daemon DB (SQLite): “intent + reconcile bookkeeping”
**Tables**
- `clusters(id, created_at, provider_bootstrap, bootstrap_public_ip, uncloud_context_name, status, last_error)`
- `pools(id, cluster_id, name, provider, region, instance_type, desired_replicas)`
- `machines(id, cluster_id, provider, provider_machine_id, name, public_ip, region, role, desired_state, observed_state, last_join_attempt_at, last_seen_by_collector_at, last_error)`
- `reconcile_events(id, cluster_id, ts, kind, status, details_json)`
- `api_tokens(token_hash, created_at, revoked_at)`

### 11.2 Collector central DB (SQLite): “actuality”
**Tables**
- `node_last_seen(node_id, node_name, last_seen_ts, last_snapshot_json)`
- `container_last_seen(node_id, container_id, container_name, last_seen_ts, last_snapshot_json)`
- optional rollup tables: `node_metrics_1m`, `container_metrics_1m`

---

## 12. Reconciliation status model (computed, manual actions only)

Provisioner daemon continuously computes drift (but does not act automatically):

- **PROVISIONED_NOT_JOINED**: VM exists (provider), not joined to Uncloud
- **JOINED_NO_COLLECTOR**: joined to Uncloud, but collector-node not running (needs deploy/redeploy)
- **COLLECTOR_STALE**: collector exists but last_seen older than threshold (e.g., > 2 intervals)
- **INTENT_MISMATCH**: desired pool size differs from number of provisioned machines

UI shows drift and offers actions:
- Join machine(s)
- Deploy collectors globally
- Delete VM(s)
- Refresh status

---

## 13. Provisioner daemon UI (published via Uncloud ingress)

### 13.1 Publishing
`provisioner-daemon` is made web-accessible via Uncloud publishing:
- `uc run -p .../https` or Compose `x-ports` citeturn5view1turn1search6
Caddy is already present after init. citeturn1search11turn0search1

### 13.2 UI pages (MVP)
1. **Overview**
   - clusters, pools, counts by state
   - collector health summary (last_seen)
2. **Pools**
   - desired replicas, provider/region/type
   - “Scale” action (creates VMs only)
3. **Machines**
   - list: provider id, ip, role, state
   - actions: Join / Delete (manual)
4. **Collectors / Metrics**
   - nodes last seen, CPU/mem summaries
   - per-node container table (cpu/mem/rx/tx/restarts)
5. **Reconcile**
   - drift items + recommended manual actions
6. **Actions / Logs**
   - reconcile_events table (with command output summaries)

UI refresh:
- polling every 5–10s (MVP)

---

## 14. Provisioner daemon HTTP API (MVP)

### 14.1 Intent operations
- `GET /v1/status` → merged intent + actuality + drift summary
- `GET /v1/pools`
- `POST /v1/pools/{pool}/scale` body `{ "desired": 10 }` (provider ops only)
- `GET /v1/machines`
- `POST /v1/machines/{id}/join` (runs `uc machine add`)
- `POST /v1/machines/{id}/delete` (provider delete)
- `POST /v1/collectors/deploy` (runs `uc deploy` for global collectors)
- `GET /v1/events` (reconcile_events)

### 14.2 Auth (MVP)
- `Authorization: Bearer <token>`

---

## 15. Uncloud interaction points (daemon executes these)

Provisioner daemon shells out to `uc`(or implements the uncloud go api) for:

- `uc machine add` for join 
- `uc deploy` to deploy global collector daemon everywhere
- optionally `uc run` (bootstrap stack deployment, pinned via `-m` or `x-machines`) 
Bootstrap step (only once):
- `uc machine init` 

---

## 16. Minimal system Compose manifests (conceptual)

The daemon can generate these internally:

### 16.1 `system-bootstrap.yaml` (pinned to bootstrap)
- `collector-central` (replicas=1; pinned)
- `provisioner-daemon` (replicas=1; pinned; published via `x-ports`)

### 16.2 `system-collectors.yaml` (global)
- `collector-node`
  - `deploy.mode: global`
  - mounts docker socket (or is this taken care of by uncloud?)
  - env points to central collector service name

---

## 17. Documentation references (Uncloud)

```text
Uncloud overview:
https://uncloud.run/docs/
https://uncloud.run/

Bootstrap a cluster (uc machine init):
https://uncloud.run/docs/cli-reference/uc_machine_init/

Join a machine (uc machine add):
https://uncloud.run/docs/cli-reference/uc_machine_add/

Run a service (uc run):
https://uncloud.run/docs/cli-reference/uc_run/

Deploy from Compose (uc deploy):
https://uncloud.run/docs/cli-reference/uc_deploy/

Scale a service (uc scale):
https://uncloud.run/docs/cli-reference/uc_scale/

Publishing services / x-ports:
https://uncloud.run/docs/concepts/ingress/publishing-services/

Managing Caddy (auto-deployed on init):
https://uncloud.run/docs/concepts/ingress/managing-caddy/

Deploy to specific machines (x-machines):
https://uncloud.run/docs/guides/deployments/deploy-specific-machines

Deploy a global service (deploy.mode: global; note manual redeploy on new machines):
https://uncloud.run/docs/guides/deployments/deploy-global-services

Getting started (examples of machine init and what it does):
https://uncloud.run/docs/getting-started/deploy-demo-app/
```

---

## 18. MVP acceptance criteria

1. Operator runs **one command**: `provisioner bootstrap ...`
   - first VM is created
   - Uncloud cluster is initialized (`uc machine init`)
   - `provisioner-daemon` UI is reachable via HTTPS

2. Operator can set pool desired size to N:
   - daemon provisions N VMs
   - UI shows them as `PROVISIONED_NOT_JOINED`

3. Operator can click/execute:
   - **Join** → daemon runs `uc machine add`
   - **Deploy collectors** → daemon runs `uc deploy` of global collector

4. UI shows:
   - node+container stats updating (central collector snapshot changes every interval)
   - drift status (joined but no collector / stale collector / etc.)
   - reconcile events history

Anything beyond this is explicitly out of MVP scope.

---

## provisioner is aliased to maestro on the client laptop or machine
