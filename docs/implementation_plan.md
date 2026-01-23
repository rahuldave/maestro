# Maestro Implementation Plan

> A multi-phase implementation plan for building the Provisioner + Collector system on Uncloud.

## Table of Contents

1. [Overview](#overview)
2. [Phase 0: Project Foundation](#phase-0-project-foundation)
3. [Phase 1: Core Infrastructure](#phase-1-core-infrastructure)
4. [Phase 2A: OrbStack Provider](#phase-2a-orbstack-provider)
5. [Phase 3: Collector Binary](#phase-3-collector-binary)
6. [Phase 4: Provisioner Binary](#phase-4-provisioner-binary)
7. [Phase 4.5: Integration Testing with OrbStack](#phase-45-integration-testing-with-orbstack)
8. [Phase 2B: SSH Infrastructure + DigitalOcean](#phase-2b-ssh-infrastructure--digitalocean)
9. [Phase 2C: Hetzner Provider](#phase-2c-hetzner-provider)
10. [Phase 5: Web UI](#phase-5-web-ui)
11. [Phase 6: E2E Testing](#phase-6-e2e-testing)
12. [Phase 7: Documentation & Release](#phase-7-documentation--release)
13. [Post-MVP: uc Command Proxy](#post-mvp-uc-command-proxy)

---

## Overview

### Architecture Summary

```
┌─────────────────────────────────────────────────────────────────────────┐
│                           BOOTSTRAP NODE                                 │
│  ┌─────────────────────┐  ┌─────────────────────┐  ┌─────────────────┐ │
│  │ provisioner-daemon  │  │  collector-central  │  │     caddy       │ │
│  │  (UI + API + DB)    │  │   (metrics DB)      │  │  (auto HTTPS)   │ │
│  └─────────────────────┘  └─────────────────────┘  └─────────────────┘ │
└─────────────────────────────────────────────────────────────────────────┘
                                    ▲
                                    │ WireGuard mesh (Uncloud)
                                    ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                           WORKER NODES (N)                               │
│  ┌─────────────────────┐                                                │
│  │   collector-node    │  (global service, one per joined node)        │
│  │  (scrapes metrics)  │                                                │
│  └─────────────────────┘                                                │
└─────────────────────────────────────────────────────────────────────────┘
```

### Binaries

| Binary | Modes | Purpose |
|--------|-------|---------|
| `provisioner` | `client`, `daemon` | VM provisioning, cluster management, UI/API |
| `collector` | `node`, `central` | Metrics collection and aggregation |

### Tech Stack

- **Language:** Go 1.23+
- **Database:** SQLite (embedded)
- **UI:** Go templates + Tailwind CSS
- **Container Orchestration:** Uncloud
- **Providers:** OrbStack (local dev), Hetzner Cloud, DigitalOcean

---

## Phase 0: Project Foundation

**Goal:** Establish project structure, tooling, and development workflow.

### 0.1 Directory Structure

```
maestro/
├── cmd/
│   ├── provisioner/       # provisioner binary entry point
│   │   └── main.go
│   └── collector/         # collector binary entry point
│       └── main.go
├── internal/
│   ├── config/            # configuration management
│   ├── database/          # SQLite helpers and migrations
│   ├── provider/          # cloud provider interface + implementations
│   │   ├── provider.go    # interface definition
│   │   ├── orbstack/      # local dev (macOS)
│   │   ├── hetzner/
│   │   └── digitalocean/
│   ├── provisioner/       # provisioner business logic
│   │   ├── client/        # client mode
│   │   ├── daemon/        # daemon mode
│   │   ├── bootstrap/     # bootstrap flow
│   │   └── api/           # HTTP API handlers
│   ├── collector/         # collector business logic
│   │   ├── node/          # node collector
│   │   ├── central/       # central collector
│   │   └── api/           # collector API
│   ├── uncloud/           # uncloud integration layer
│   ├── metrics/           # metrics types and helpers
│   └── ui/                # UI templates and assets
│       ├── templates/
│       └── static/
├── pkg/                   # public packages (if any)
├── docs/                  # documentation
├── scripts/               # build, test, deploy scripts
├── migrations/            # SQL migrations
├── docker/                # Dockerfiles
│   ├── provisioner.Dockerfile
│   └── collector.Dockerfile
├── compose/               # generated compose files
├── go.mod
├── go.sum
├── Makefile
├── CLAUDE.md
└── README.md
```

### 0.2 Go Module Initialization

```bash
go mod init github.com/rahulrahul/maestro
```

### 0.3 Development Tooling

**Makefile targets:**
```makefile
.PHONY: all build test lint fmt vet clean

all: lint test build

build:
	go build -o bin/provisioner ./cmd/provisioner
	go build -o bin/collector ./cmd/collector

test:
	go test -v -race -cover ./...

lint:
	golangci-lint run ./...

fmt:
	go fmt ./...
	goimports -w .

vet:
	go vet ./...

clean:
	rm -rf bin/
```

**Linting configuration (`.golangci.yml`):**
```yaml
linters:
  enable:
    - errcheck
    - gosimple
    - govet
    - ineffassign
    - staticcheck
    - unused
    - gofmt
    - goimports
    - misspell
    - unconvert
    - gosec

linters-settings:
  errcheck:
    check-blank: true
  govet:
    check-shadowing: true

issues:
  exclude-use-default: false
```

### 0.4 Testing Strategy

Each phase must include:
1. **Unit tests** - for individual functions/methods
2. **Integration tests** - for component interactions
3. **Table-driven tests** - for comprehensive coverage
4. **Mocks/fakes** - for external dependencies

**Test file naming:**
- `foo.go` → `foo_test.go`
- Integration tests: `foo_integration_test.go` with `// +build integration` tag

### 0.5 Documentation Requirements

Each phase must produce:
1. **Code comments** - exported functions/types must have godoc
2. **README updates** - feature documentation
3. **API documentation** - for any HTTP endpoints
4. **Architecture Decision Records (ADRs)** - for significant decisions

### 0.6 Deliverables

- [ ] Go module initialized
- [ ] Directory structure created
- [ ] Makefile with build/test/lint targets
- [ ] `.golangci.yml` configured
- [ ] CI workflow (GitHub Actions or similar)
- [ ] Basic README.md

### 0.7 Testing Phase 0

```bash
make lint   # Should pass with no errors
make test   # Should pass (even if no tests yet)
make build  # Should produce binaries (even if minimal)
```

---

## Phase 1: Core Infrastructure

**Goal:** Build foundational components used across the application.

### 1.1 Configuration Management

**File:** `internal/config/config.go`

```go
type Config struct {
    // Common
    LogLevel    string `env:"LOG_LEVEL" default:"info"`
    DataDir     string `env:"DATA_DIR" default:"/var/lib/maestro"`

    // Provisioner Client
    DaemonURL   string `env:"DAEMON_URL"`
    AdminToken  string `env:"ADMIN_TOKEN"`

    // Provisioner Daemon
    ListenAddr  string `env:"LISTEN_ADDR" default:":8080"`
    DatabaseURL string `env:"DATABASE_URL"`

    // Collector Node
    CentralURL  string `env:"CENTRAL_URL"`
    NodeID      string `env:"NODE_ID"`
    ReportInterval time.Duration `env:"REPORT_INTERVAL" default:"30s"`

    // Collector Central
    CentralListenAddr string `env:"CENTRAL_LISTEN_ADDR" default:":9090"`

    // Provider credentials (daemon only)
    HetznerToken    string `env:"HETZNER_TOKEN"`
    DigitalOceanToken string `env:"DIGITALOCEAN_TOKEN"`
}
```

**Features:**
- Environment variable loading
- Config file support (YAML)
- Validation
- Sensible defaults

### 1.2 Logging

**File:** `internal/log/log.go`

- Structured logging (slog or zerolog)
- Log levels: debug, info, warn, error
- JSON output for production
- Human-readable for development

### 1.3 Database Layer

**File:** `internal/database/database.go`

```go
type DB struct {
    *sql.DB
}

func Open(path string) (*DB, error)
func (db *DB) Migrate(migrations fs.FS) error
func (db *DB) Close() error
```

**Migrations structure:**
```
migrations/
├── provisioner/
│   ├── 001_initial.sql
│   └── 002_add_pools.sql
└── collector/
    └── 001_initial.sql
```

### 1.4 Provider Interface

**File:** `internal/provider/provider.go`

```go
type Provider interface {
    Name() string
    CreateVM(ctx context.Context, req CreateVMRequest) (*VM, error)
    DeleteVM(ctx context.Context, id string) error
    GetVM(ctx context.Context, id string) (*VM, error)
    ListVMs(ctx context.Context, filter VMFilter) ([]*VM, error)
}

type CreateVMRequest struct {
    Name         string
    Region       string
    InstanceType string
    SSHPublicKey string
    Tags         map[string]string
}

type VM struct {
    ID           string
    ProviderID   string
    Name         string
    PublicIP     string
    PrivateIP    string
    Region       string
    InstanceType string
    Status       VMStatus
    Tags         map[string]string
    CreatedAt    time.Time
}

type VMStatus string

const (
    VMStatusPending  VMStatus = "pending"
    VMStatusRunning  VMStatus = "running"
    VMStatusStopped  VMStatus = "stopped"
    VMStatusDeleted  VMStatus = "deleted"
    VMStatusUnknown  VMStatus = "unknown"
)
```

### 1.5 Common Types

**File:** `internal/types/types.go`

```go
// Machine states for reconciliation
type MachineState string

const (
    MachineStateProvisionedNotJoined MachineState = "PROVISIONED_NOT_JOINED"
    MachineStateJoinedUC             MachineState = "JOINED_UC"
    MachineStateJoinedNoCollector    MachineState = "JOINED_NO_COLLECTOR"
    MachineStateHealthy              MachineState = "HEALTHY"
    MachineStateCollectorStale       MachineState = "COLLECTOR_STALE"
)
```

### 1.6 Deliverables

- [ ] `internal/config/` - configuration management
- [ ] `internal/log/` - structured logging
- [ ] `internal/database/` - SQLite wrapper + migrations
- [ ] `internal/provider/provider.go` - interface definition
- [ ] `internal/types/` - common types

### 1.7 Testing Phase 1

```bash
# Unit tests for config loading
go test -v ./internal/config/...

# Unit tests for database operations
go test -v ./internal/database/...

# Verify migrations run correctly
go test -v ./internal/database/... -run TestMigrations
```

### 1.8 Documentation Phase 1

- [ ] Godoc for all exported types
- [ ] `docs/architecture.md` - system architecture overview
- [ ] `docs/configuration.md` - all config options

---

## Phase 2A: OrbStack Provider

**Goal:** Implement OrbStack provider for local development and testing (no SSH needed).

> **Why OrbStack first?** OrbStack doesn't require SSH key management, allowing us to build and test the core binary logic before adding SSH complexity.

### 2A.1 OrbStack Provider Implementation

**File:** `internal/provider/orbstack/orbstack.go`

```go
type OrbStackProvider struct{}

func New() (*OrbStackProvider, error)
func (p *OrbStackProvider) Name() string { return "orbstack" }
func (p *OrbStackProvider) CreateVM(ctx context.Context, req provider.CreateVMRequest) (*provider.VM, error)
func (p *OrbStackProvider) DeleteVM(ctx context.Context, id string) error
func (p *OrbStackProvider) GetVM(ctx context.Context, id string) (*provider.VM, error)
func (p *OrbStackProvider) ListVMs(ctx context.Context, filter provider.VMFilter) ([]*provider.VM, error)

// OrbStack-specific: run command on VM without SSH
func (p *OrbStackProvider) RunCommand(ctx context.Context, vmName string, cmd []string) ([]byte, error)
```

**CLI commands used:**
```bash
# Create VM (synchronous - returns when ready)
orb create ubuntu:24.04 <name>

# Delete VM
orb delete <name>

# Get VM info (JSON)
orb info <name> --format json
# Returns: {"record": {...}, "ip4": "192.168.x.x", "ip6": "..."}

# List VMs (JSON)
orb list --format json

# Run command on VM (no SSH needed)
orb -m <name> <command>
```

**Key characteristics:**
- No SSH key management needed - OrbStack handles it transparently
- No API token required
- Machine creation is synchronous
- Can run commands via `orb -m <name>` instead of SSH
- VMs accessible at `<name>.orb.local`

**Supported distros:** ubuntu, debian, fedora, alpine, arch, etc.

### 2A.2 Command Executor Interface

To abstract SSH vs OrbStack command execution:

**File:** `internal/provider/executor.go`

```go
// CommandExecutor runs commands on a VM
type CommandExecutor interface {
    Run(ctx context.Context, vmID string, cmd []string) (stdout, stderr []byte, err error)
    RunStream(ctx context.Context, vmID string, cmd []string, stdout, stderr io.Writer) error
}

// OrbStack implementation
type OrbStackExecutor struct{}

func (e *OrbStackExecutor) Run(ctx context.Context, vmID string, cmd []string) ([]byte, []byte, error) {
    // orb -m <vmID> <cmd...>
}

// SSH implementation (for Phase 2B)
type SSHExecutor struct {
    privateKey []byte
    user       string
}

func (e *SSHExecutor) Run(ctx context.Context, vmID string, cmd []string) ([]byte, []byte, error) {
    // SSH to VM and run command
}
```

### 2A.3 Deliverables

- [ ] `internal/provider/orbstack/` - OrbStack provider
- [ ] `internal/provider/executor.go` - Command executor interface
- [ ] `internal/provider/factory.go` - Provider factory (OrbStack only for now)

### 2A.4 Testing Phase 2A

```bash
# Unit tests
go test -v ./internal/provider/orbstack/...

# Integration tests (requires OrbStack on macOS)
go test -v -tags=integration ./internal/provider/orbstack/...
```

### 2A.5 Documentation Phase 2A

- [ ] Godoc for OrbStack provider
- [ ] `docs/providers.md` - Started, OrbStack section complete

---

## Phase 2B: SSH Infrastructure + DigitalOcean

> **Note:** This phase comes AFTER Phase 4 (Provisioner Binary) so we can integration test with OrbStack first.

**Goal:** Add SSH key management and DigitalOcean provider.

### 2B.1 SSH Key Management

**File:** `internal/ssh/keys.go`

```go
// KeyPair represents an SSH key pair
type KeyPair struct {
    PrivateKey []byte
    PublicKey  []byte
    Fingerprint string
}

// GenerateKeyPair creates a new ED25519 key pair
func GenerateKeyPair() (*KeyPair, error)

// LoadKeyPair loads a key pair from files
func LoadKeyPair(privatePath string) (*KeyPair, error)

// SaveKeyPair saves a key pair to files
func (kp *KeyPair) Save(privatePath string) error
```

**File:** `internal/ssh/executor.go`

```go
type SSHExecutor struct {
    privateKey []byte
    user       string
    timeout    time.Duration
}

func NewSSHExecutor(privateKey []byte, user string) *SSHExecutor
func (e *SSHExecutor) Run(ctx context.Context, host string, cmd []string) ([]byte, []byte, error)
func (e *SSHExecutor) RunStream(ctx context.Context, host string, cmd []string, stdout, stderr io.Writer) error
```

### 2B.2 DigitalOcean Provider

**File:** `internal/provider/digitalocean/digitalocean.go`

```go
type DigitalOceanProvider struct {
    client     *godo.Client
    sshKeyID   int  // DO SSH key ID for injection
}

func New(token string, sshPublicKey []byte) (*DigitalOceanProvider, error)
func (p *DigitalOceanProvider) Name() string
func (p *DigitalOceanProvider) CreateVM(ctx context.Context, req provider.CreateVMRequest) (*provider.VM, error)
func (p *DigitalOceanProvider) DeleteVM(ctx context.Context, id string) error
func (p *DigitalOceanProvider) GetVM(ctx context.Context, id string) (*provider.VM, error)
func (p *DigitalOceanProvider) ListVMs(ctx context.Context, filter provider.VMFilter) ([]*provider.VM, error)
```

**Key implementation details:**
- Register SSH public key with DO on provider init
- Inject key ID during droplet creation
- Wait for droplet to be ready (status: active)
- Use public IP for SSH access

**Dependencies:**
- `github.com/digitalocean/godo`

### 2B.3 Deliverables

- [ ] `internal/ssh/` - SSH key management and executor
- [ ] `internal/provider/digitalocean/` - DigitalOcean provider
- [ ] Update factory with DigitalOcean

### 2B.4 Testing Phase 2B

```bash
# Unit tests
go test -v ./internal/ssh/...
go test -v ./internal/provider/digitalocean/...

# Integration tests (requires DO token)
DIGITALOCEAN_TOKEN=xxx go test -v -tags=integration ./internal/provider/digitalocean/...
```

---

## Phase 2C: Hetzner Provider

**Goal:** Add Hetzner Cloud provider (same pattern as DigitalOcean).

### 2C.1 Hetzner Provider

**File:** `internal/provider/hetzner/hetzner.go`

```go
type HetznerProvider struct {
    client     *hcloud.Client
    sshKeyID   int64  // Hetzner SSH key ID
}

func New(token string, sshPublicKey []byte) (*HetznerProvider, error)
func (p *HetznerProvider) Name() string
func (p *HetznerProvider) CreateVM(ctx context.Context, req provider.CreateVMRequest) (*provider.VM, error)
func (p *HetznerProvider) DeleteVM(ctx context.Context, id string) error
func (p *HetznerProvider) GetVM(ctx context.Context, id string) (*provider.VM, error)
func (p *HetznerProvider) ListVMs(ctx context.Context, filter provider.VMFilter) ([]*provider.VM, error)
```

**Dependencies:**
- `github.com/hetznercloud/hcloud-go/v2`

**Key implementation details:**
- Register SSH public key with Hetzner on provider init
- Inject key ID during server creation
- Server type mapping (cx11, cx21, etc.)
- Datacenter/location mapping
- Tagging/labeling support
- Wait for server ready with timeout

### 2C.2 Deliverables

- [ ] `internal/provider/hetzner/` - Hetzner provider
- [ ] Update factory with Hetzner

### 2C.3 Testing Phase 2C

```bash
# Unit tests
go test -v ./internal/provider/hetzner/...

# Integration tests (requires Hetzner token)
HETZNER_TOKEN=xxx go test -v -tags=integration ./internal/provider/hetzner/...
```

### 2C.4 Documentation Phase 2C

- [ ] Complete `docs/providers.md` with Hetzner section
- [ ] Godoc for Hetzner provider

---

## Phase 3: Collector Binary

**Goal:** Build the collector binary with node and central modes.

### 3.1 Metrics Types

**File:** `internal/metrics/types.go`

```go
type NodeSnapshot struct {
    ClusterID    string              `json:"cluster_id"`
    NodeID       string              `json:"node_id"`
    NodeName     string              `json:"node_name"`
    TimestampMs  int64               `json:"ts_unix_ms"`
    Node         NodeMetrics         `json:"node"`
    Containers   []ContainerMetrics  `json:"containers"`
}

type NodeMetrics struct {
    CPUPercent    float64 `json:"cpu_pct"`
    Load1         float64 `json:"load1"`
    Load5         float64 `json:"load5"`
    Load15        float64 `json:"load15"`
    MemUsedBytes  uint64  `json:"mem_used_bytes"`
    MemTotalBytes uint64  `json:"mem_total_bytes"`
    DiskUsedBytes uint64  `json:"disk_used_bytes"`
    DiskTotalBytes uint64 `json:"disk_total_bytes"`
    RxBytes       uint64  `json:"rx_bytes"`
    TxBytes       uint64  `json:"tx_bytes"`
}

type ContainerMetrics struct {
    ID        string  `json:"id"`
    Name      string  `json:"name"`
    Image     string  `json:"image"`
    CPUPercent float64 `json:"cpu_pct"`
    MemBytes  uint64  `json:"mem_bytes"`
    RxBytes   uint64  `json:"rx_bytes"`
    TxBytes   uint64  `json:"tx_bytes"`
    Restarts  int     `json:"restarts"`
}
```

### 3.2 Node Collector

**File:** `internal/collector/node/collector.go`

```go
type NodeCollector struct {
    nodeID       string
    clusterID    string
    centralURL   string
    interval     time.Duration
    dockerClient *docker.Client
    httpClient   *http.Client
}

func New(cfg Config) (*NodeCollector, error)
func (c *NodeCollector) Run(ctx context.Context) error
func (c *NodeCollector) scrapeNodeMetrics() (*metrics.NodeMetrics, error)
func (c *NodeCollector) scrapeContainerMetrics() ([]metrics.ContainerMetrics, error)
func (c *NodeCollector) sendReport(snapshot *metrics.NodeSnapshot) error
```

**Scraping sources:**
- Node metrics: `/proc/stat`, `/proc/meminfo`, `/proc/loadavg`, `/proc/net/dev`
- Container metrics: Docker API (`/containers/json`, `/containers/{id}/stats`)

### 3.3 Central Collector

**File:** `internal/collector/central/collector.go`

```go
type CentralCollector struct {
    db           *database.DB
    listenAddr   string
}

func New(cfg Config) (*CentralCollector, error)
func (c *CentralCollector) Run(ctx context.Context) error
func (c *CentralCollector) handleReport(w http.ResponseWriter, r *http.Request)
func (c *CentralCollector) handleSnapshot(w http.ResponseWriter, r *http.Request)
func (c *CentralCollector) handleHealth(w http.ResponseWriter, r *http.Request)
func (c *CentralCollector) handleNode(w http.ResponseWriter, r *http.Request)
```

### 3.4 Central Collector API

**Endpoints:**

| Method | Path | Description |
|--------|------|-------------|
| `POST` | `/v1/report` | Receive node snapshot |
| `GET` | `/v1/snapshot` | Get latest state across all nodes |
| `GET` | `/v1/health` | Get node health (last seen times) |
| `GET` | `/v1/node/{node_id}` | Get latest snapshot for specific node |
| `GET` | `/v1/timeseries` | Get historical data (optional) |

### 3.5 Collector Database Schema

**File:** `migrations/collector/001_initial.sql`

```sql
CREATE TABLE IF NOT EXISTS node_snapshots (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    node_id TEXT NOT NULL,
    node_name TEXT NOT NULL,
    received_at INTEGER NOT NULL,
    snapshot_json TEXT NOT NULL
);

CREATE INDEX idx_node_snapshots_node_id ON node_snapshots(node_id);
CREATE INDEX idx_node_snapshots_received_at ON node_snapshots(received_at);

CREATE TABLE IF NOT EXISTS node_latest (
    node_id TEXT PRIMARY KEY,
    node_name TEXT NOT NULL,
    last_seen INTEGER NOT NULL,
    snapshot_json TEXT NOT NULL
);
```

### 3.6 Collector Binary Entry Point

**File:** `cmd/collector/main.go`

```go
func main() {
    // Parse flags
    mode := flag.String("mode", "node", "collector mode: node or central")

    switch *mode {
    case "node":
        runNodeCollector()
    case "central":
        runCentralCollector()
    default:
        log.Fatal("unknown mode")
    }
}
```

### 3.7 Deliverables

- [ ] `internal/metrics/` - metrics types
- [ ] `internal/collector/node/` - node collector
- [ ] `internal/collector/central/` - central collector
- [ ] `internal/collector/api/` - central API handlers
- [ ] `cmd/collector/main.go` - binary entry point
- [ ] `migrations/collector/` - database migrations
- [ ] `docker/collector.Dockerfile` - container image

### 3.8 Testing Phase 3

```bash
# Unit tests for metrics scraping
go test -v ./internal/collector/node/...

# Unit tests for central collector
go test -v ./internal/collector/central/...

# Integration test: node → central communication
go test -v -tags=integration ./internal/collector/...

# Manual test: run central, then node
bin/collector -mode central &
bin/collector -mode node -central-url http://localhost:9090
```

### 3.9 Documentation Phase 3

- [ ] `docs/collector.md` - collector architecture and configuration
- [ ] `docs/collector-api.md` - central collector API reference
- [ ] Godoc for collector packages

---

## Phase 4: Provisioner Binary

**Goal:** Build the provisioner binary with client and daemon modes.

### 4.1 Uncloud Integration

**File:** `internal/uncloud/uncloud.go`

```go
type UncloudClient struct {
    sshKey     string
    contextName string
}

func New(sshKey, contextName string) *UncloudClient
func (u *UncloudClient) MachineInit(ctx context.Context, host string) error
func (u *UncloudClient) MachineAdd(ctx context.Context, host string) error
func (u *UncloudClient) Deploy(ctx context.Context, composePath string) error
func (u *UncloudClient) Run(ctx context.Context, opts RunOptions) error
```

**Implementation approach:**
- Shell out to `uc` CLI (simpler, more maintainable)
- Capture stdout/stderr for logging
- Parse output for status

### 4.2 Provisioner Daemon

**File:** `internal/provisioner/daemon/daemon.go`

```go
type Daemon struct {
    db            *database.DB
    providers     map[string]provider.Provider
    uncloud       *uncloud.UncloudClient
    collectorURL  string
    listenAddr    string
}

func New(cfg Config) (*Daemon, error)
func (d *Daemon) Run(ctx context.Context) error

// Pool operations
func (d *Daemon) CreatePool(ctx context.Context, pool Pool) error
func (d *Daemon) ScalePool(ctx context.Context, poolName string, desired int) error
func (d *Daemon) ListPools(ctx context.Context) ([]Pool, error)

// Machine operations
func (d *Daemon) ListMachines(ctx context.Context) ([]Machine, error)
func (d *Daemon) JoinMachine(ctx context.Context, machineID string) error
func (d *Daemon) DeleteMachine(ctx context.Context, machineID string) error

// Collector operations
func (d *Daemon) DeployCollectors(ctx context.Context) error

// Status
func (d *Daemon) GetStatus(ctx context.Context) (*Status, error)
func (d *Daemon) ComputeDrift(ctx context.Context) ([]DriftItem, error)
```

### 4.3 Provisioner Daemon Database Schema

**File:** `migrations/provisioner/001_initial.sql`

```sql
CREATE TABLE IF NOT EXISTS clusters (
    id TEXT PRIMARY KEY,
    created_at INTEGER NOT NULL,
    provider_bootstrap TEXT NOT NULL,
    bootstrap_public_ip TEXT,
    uncloud_context_name TEXT,
    status TEXT NOT NULL,
    last_error TEXT
);

CREATE TABLE IF NOT EXISTS pools (
    id TEXT PRIMARY KEY,
    cluster_id TEXT NOT NULL REFERENCES clusters(id),
    name TEXT NOT NULL,
    provider TEXT NOT NULL,
    region TEXT NOT NULL,
    instance_type TEXT NOT NULL,
    desired_replicas INTEGER NOT NULL DEFAULT 0,
    UNIQUE(cluster_id, name)
);

CREATE TABLE IF NOT EXISTS machines (
    id TEXT PRIMARY KEY,
    cluster_id TEXT NOT NULL REFERENCES clusters(id),
    pool_id TEXT REFERENCES pools(id),
    provider TEXT NOT NULL,
    provider_machine_id TEXT NOT NULL,
    name TEXT NOT NULL,
    public_ip TEXT,
    region TEXT,
    role TEXT NOT NULL,
    desired_state TEXT NOT NULL,
    observed_state TEXT NOT NULL,
    last_join_attempt_at INTEGER,
    last_seen_by_collector_at INTEGER,
    last_error TEXT
);

CREATE TABLE IF NOT EXISTS reconcile_events (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    cluster_id TEXT NOT NULL REFERENCES clusters(id),
    ts INTEGER NOT NULL,
    kind TEXT NOT NULL,
    status TEXT NOT NULL,
    details_json TEXT
);

CREATE TABLE IF NOT EXISTS api_tokens (
    token_hash TEXT PRIMARY KEY,
    created_at INTEGER NOT NULL,
    revoked_at INTEGER
);
```

### 4.4 Provisioner Daemon API

**File:** `internal/provisioner/api/api.go`

| Method | Path | Description |
|--------|------|-------------|
| `GET` | `/v1/status` | Merged intent + actuality + drift |
| `GET` | `/v1/pools` | List pools |
| `POST` | `/v1/pools` | Create pool |
| `POST` | `/v1/pools/{pool}/scale` | Scale pool |
| `GET` | `/v1/machines` | List machines |
| `POST` | `/v1/machines/{id}/join` | Join machine to Uncloud |
| `DELETE` | `/v1/machines/{id}` | Delete machine |
| `POST` | `/v1/collectors/deploy` | Deploy collectors globally |
| `GET` | `/v1/events` | List reconcile events |

### 4.5 Provisioner Client

**File:** `internal/provisioner/client/client.go`

```go
type Client struct {
    daemonURL  string
    token      string
    httpClient *http.Client
}

func New(daemonURL, token string) *Client

// All operations proxy to daemon
func (c *Client) Status(ctx context.Context) (*Status, error)
func (c *Client) ListPools(ctx context.Context) ([]Pool, error)
func (c *Client) ScalePool(ctx context.Context, pool string, desired int) error
func (c *Client) ListMachines(ctx context.Context) ([]Machine, error)
func (c *Client) JoinMachine(ctx context.Context, id string) error
func (c *Client) DeleteMachine(ctx context.Context, id string) error
func (c *Client) DeployCollectors(ctx context.Context) error
```

### 4.6 Bootstrap Flow

**File:** `internal/provisioner/bootstrap/bootstrap.go`

```go
type Bootstrapper struct {
    provider     provider.Provider
    sshKeyPath   string
}

func New(provider provider.Provider, sshKeyPath string) *Bootstrapper

func (b *Bootstrapper) Bootstrap(ctx context.Context, opts BootstrapOptions) (*BootstrapResult, error)
```

**Bootstrap steps:**
1. Create VM via provider API
2. Wait for VM to be ready
3. SSH into VM, install prerequisites (Docker, uc CLI)
4. Run `uc machine init`
5. Deploy `collector-central` (pinned)
6. Deploy `provisioner-daemon` (pinned, published via HTTPS)
7. Return daemon URL + admin token

### 4.7 CLI Commands

**File:** `cmd/provisioner/main.go`

```go
// Commands:
// provisioner bootstrap --provider hetzner|do [flags]
// provisioner status
// provisioner pools ls
// provisioner pool set <name> --provider <p> --region <r> --size <s>
// provisioner pool scale <name> <count>
// provisioner machines ls
// provisioner machines join <id>
// provisioner collectors deploy
// provisioner ui open
```

**Use cobra for CLI:**
- `github.com/spf13/cobra`

### 4.8 Compose Templates

**File:** `internal/provisioner/compose/templates.go`

```go
// system-bootstrap.yaml template
const BootstrapComposeTemplate = `
services:
  collector-central:
    image: {{.CollectorImage}}
    command: ["-mode", "central"]
    volumes:
      - collector-data:/data
    x-machines:
      - {{.BootstrapMachine}}

  provisioner-daemon:
    image: {{.ProvisionerImage}}
    command: ["-mode", "daemon"]
    environment:
      - ADMIN_TOKEN={{.AdminToken}}
      - COLLECTOR_URL=http://collector-central:9090
    volumes:
      - provisioner-data:/data
    x-ports:
      - {{.DaemonDomain}}:8080/https
    x-machines:
      - {{.BootstrapMachine}}

volumes:
  collector-data:
  provisioner-data:
`

// system-collectors.yaml template
const CollectorsComposeTemplate = `
services:
  collector-node:
    image: {{.CollectorImage}}
    command: ["-mode", "node"]
    environment:
      - CENTRAL_URL=http://collector-central:9090
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
    deploy:
      mode: global
`
```

### 4.9 Deliverables

- [ ] `internal/uncloud/` - Uncloud CLI wrapper
- [ ] `internal/provisioner/daemon/` - daemon implementation
- [ ] `internal/provisioner/client/` - client implementation
- [ ] `internal/provisioner/bootstrap/` - bootstrap flow
- [ ] `internal/provisioner/api/` - HTTP API handlers
- [ ] `internal/provisioner/compose/` - compose templates
- [ ] `cmd/provisioner/main.go` - binary entry point
- [ ] `migrations/provisioner/` - database migrations
- [ ] `docker/provisioner.Dockerfile` - container image

### 4.10 Testing Phase 4

```bash
# Unit tests
go test -v ./internal/provisioner/...
go test -v ./internal/uncloud/...

# Integration tests (mock providers)
go test -v -tags=integration ./internal/provisioner/...

# E2E bootstrap test (requires real provider credentials)
HETZNER_TOKEN=xxx ./bin/provisioner bootstrap --provider hetzner --region fsn1
```

### 4.11 Documentation Phase 4

- [ ] `docs/provisioner.md` - provisioner architecture
- [ ] `docs/provisioner-api.md` - daemon API reference
- [ ] `docs/bootstrap.md` - bootstrap flow documentation
- [ ] `docs/cli.md` - CLI command reference

---

## Phase 4.5: Integration Testing with OrbStack

**Goal:** Validate the complete system flow using OrbStack before adding cloud providers.

> **Why here?** OrbStack doesn't need SSH, so we can test the full bootstrap → add workers → deploy collectors flow locally.

### 4.5.1 Integration Test Scenarios

**Scenario 1: Bootstrap Flow**
```bash
# 1. Create OrbStack VM for bootstrap node
# 2. Install Docker + uc CLI on VM (via orb -m)
# 3. Run uc machine init
# 4. Deploy collector-central + provisioner-daemon
# 5. Verify daemon is accessible
# 6. Verify collector-central is running
```

**Scenario 2: Scale Workers**
```bash
# 1. Create 2 more OrbStack VMs
# 2. Call daemon API to join machines (uc machine add)
# 3. Deploy collectors globally
# 4. Verify all 3 nodes reporting metrics
```

**Scenario 3: Drift Detection**
```bash
# 1. Stop a collector manually
# 2. Verify daemon detects drift (COLLECTOR_STALE)
# 3. Redeploy collectors
# 4. Verify drift resolved
```

### 4.5.2 Test Implementation

**File:** `tests/integration/orbstack_test.go`

```go
//go:build integration

func TestBootstrapWithOrbStack(t *testing.T) {
    // Skip if not on macOS or OrbStack not installed
    if runtime.GOOS != "darwin" {
        t.Skip("OrbStack only available on macOS")
    }

    provider, _ := orbstack.New()

    // Create bootstrap VM
    vm, err := provider.CreateVM(ctx, provider.CreateVMRequest{
        Name: "maestro-test-bootstrap",
        // ...
    })
    require.NoError(t, err)
    defer provider.DeleteVM(ctx, vm.ID)

    // Run bootstrap
    // ...
}
```

### 4.5.3 Running Integration Tests

```bash
# Run OrbStack integration tests
go test -v -tags=integration ./tests/integration/... -run OrbStack

# Clean up any leftover test VMs
orb list | grep maestro-test | xargs -I {} orb delete {}
```

### 4.5.4 Deliverables

- [ ] `tests/integration/orbstack_test.go` - OrbStack integration tests
- [ ] `tests/integration/helpers.go` - Test utilities
- [ ] All scenarios passing before moving to Phase 2B

---

## Phase 5: Web UI

**Goal:** Build the provisioner daemon web UI.

### 5.1 Template Structure

```
internal/ui/
├── templates/
│   ├── layout.html       # base layout with Tailwind
│   ├── overview.html     # dashboard overview
│   ├── pools.html        # pool management
│   ├── machines.html     # machine list
│   ├── collectors.html   # collector metrics
│   ├── reconcile.html    # drift and actions
│   └── events.html       # event log
└── static/
    └── (Tailwind via CDN or embedded)
```

### 5.2 UI Pages

| Page | Path | Description |
|------|------|-------------|
| Overview | `/` | Cluster summary, counts, health |
| Pools | `/pools` | Pool list, scale actions |
| Machines | `/machines` | Machine list, join/delete actions |
| Collectors | `/collectors` | Node metrics, container stats |
| Reconcile | `/reconcile` | Drift items, action buttons |
| Events | `/events` | Reconcile event history |

### 5.3 UI Handler

**File:** `internal/ui/handler.go`

```go
type UIHandler struct {
    daemon    *daemon.Daemon
    templates *template.Template
}

func New(d *daemon.Daemon) (*UIHandler, error)
func (h *UIHandler) RegisterRoutes(mux *http.ServeMux)
```

### 5.4 Styling

- Use Tailwind CSS via CDN for MVP
- Simple, functional design
- Polling for updates (5-10s interval)

### 5.5 Deliverables

- [ ] `internal/ui/templates/` - HTML templates
- [ ] `internal/ui/handler.go` - UI HTTP handlers
- [ ] `internal/ui/static/` - static assets (if any)

### 5.6 Testing Phase 5

```bash
# Template rendering tests
go test -v ./internal/ui/...

# Manual testing
bin/provisioner -mode daemon
# Open http://localhost:8080 in browser
```

### 5.7 Documentation Phase 5

- [ ] `docs/ui.md` - UI overview and screenshots
- [ ] Update README with UI section

---

## Phase 6: Integration & E2E Testing

**Goal:** Comprehensive testing of the complete system.

### 6.1 Integration Test Suite

**File:** `tests/integration/`

```go
// tests/integration/bootstrap_test.go
func TestBootstrapFlow(t *testing.T) {
    // 1. Create mock provider
    // 2. Run bootstrap
    // 3. Verify daemon is accessible
    // 4. Verify collector-central is running
}

// tests/integration/scale_test.go
func TestPoolScaling(t *testing.T) {
    // 1. Set up daemon with mock provider
    // 2. Create pool
    // 3. Scale to 3
    // 4. Verify 3 VMs created
    // 5. Join all
    // 6. Deploy collectors
    // 7. Verify metrics flowing
}

// tests/integration/reconcile_test.go
func TestDriftDetection(t *testing.T) {
    // Test various drift scenarios
}
```

### 6.2 E2E Test Suite

**File:** `tests/e2e/`

- Requires real provider credentials
- Creates actual infrastructure
- Full workflow testing
- Cleanup after tests

### 6.3 Test Infrastructure

```bash
# Run integration tests
make test-integration

# Run E2E tests (destructive, costs money)
make test-e2e HETZNER_TOKEN=xxx
```

### 6.4 Deliverables

- [ ] `tests/integration/` - integration test suite
- [ ] `tests/e2e/` - E2E test suite
- [ ] Test documentation

### 6.5 Documentation Phase 6

- [ ] `docs/testing.md` - testing guide
- [ ] Test coverage report

---

## Phase 7: Documentation & Release

**Goal:** Finalize documentation and prepare for release.

### 7.1 Documentation

- [ ] Complete README.md
- [ ] Quick start guide
- [ ] Full configuration reference
- [ ] Troubleshooting guide
- [ ] Contributing guide

### 7.2 Release Artifacts

- [ ] Multi-arch Docker images
- [ ] Release binaries (linux/amd64, linux/arm64, darwin/amd64, darwin/arm64)
- [ ] Compose files for deployment
- [ ] Installation script

### 7.3 CI/CD

- [ ] Automated testing on PR
- [ ] Automated releases on tag
- [ ] Docker image publishing

---

## Post-MVP: uc Command Proxy

**Goal:** Expose full `uc` CLI functionality through the provisioner daemon API.

> **Decision:** Option C - Hybrid approach. MVP handles provisioning commands only; post-MVP adds generic uc proxy.

### Why Proxy Through Daemon?

1. **Security:** User never gets direct SSH access to cluster machines
2. **Simplicity:** User doesn't need `uc` CLI installed locally
3. **Audit:** All commands go through daemon, can be logged
4. **Flexibility:** Add validation, rate limiting, etc.

### MVP vs Post-MVP Command Split

| MVP (Daemon handles directly) | Post-MVP (via /v1/uc proxy) |
|------------------------------|------------------------------|
| `uc machine add` | `uc logs` |
| `uc deploy` (collectors) | `uc exec` |
| | `uc scale` |
| | `uc ls`, `uc ps` |
| | `uc inspect` |
| | `uc volume *` |
| | etc. |

### Proxy API Design

**Endpoint:** `POST /v1/uc`

**Request:**
```json
{
  "command": ["logs", "-f", "myservice"],
  "stream": true,
  "timeout": 30
}
```

**Response (non-streaming):**
```json
{
  "exit_code": 0,
  "stdout": "...",
  "stderr": "...",
  "duration_ms": 1234
}
```

**Response (streaming):** Server-Sent Events (SSE) for logs/exec

### Implementation

**File:** `internal/provisioner/api/uc_proxy.go`

```go
type UCProxyHandler struct {
    socketPath string
    allowlist  []string  // Allowed command prefixes
    blocklist  []string  // Blocked commands (e.g., "machine rm")
}

func (h *UCProxyHandler) HandleProxy(w http.ResponseWriter, r *http.Request) {
    var req UCProxyRequest
    json.NewDecoder(r.Body).Decode(&req)

    // Validate command
    if err := h.validateCommand(req.Command); err != nil {
        http.Error(w, err.Error(), http.StatusForbidden)
        return
    }

    // Build uc command
    args := append([]string{"--connect", fmt.Sprintf("unix://%s", h.socketPath)}, req.Command...)
    cmd := exec.CommandContext(r.Context(), "uc", args...)

    if req.Stream {
        h.handleStreaming(w, cmd)
    } else {
        h.handleNonStreaming(w, cmd, req.Timeout)
    }
}
```

### Security Considerations

**Allowlist approach:**
```go
allowlist := []string{
    "logs",
    "exec",
    "ls", "ps",
    "inspect",
    "scale",
    "service",
    "volume",
}
```

**Blocklist (even if in allowlist):**
```go
blocklist := []string{
    "machine init",   // Only during bootstrap
    "machine rm",     // Use daemon's delete endpoint instead
    "caddy",          // System management
    "dns",            // System management
}
```

### Deliverables (Post-MVP)

- [ ] `internal/provisioner/api/uc_proxy.go` - Proxy handler
- [ ] Command validation (allowlist/blocklist)
- [ ] Streaming support for logs/exec
- [ ] Audit logging
- [ ] Rate limiting (optional)
- [ ] `docs/uc-proxy.md` - API documentation

---

## Image Deployment Strategy (No External Registry)

**Goal:** Deploy images to the cluster without requiring Docker Hub, GHCR, or any external registry.

### Overview

We use [unregistry](https://github.com/psviderski/unregistry) for efficient image distribution:

1. **CI/CD → Central:** `docker pussh` pushes images over SSH
2. **Central → Workers:** `uc deploy` or `uc image push` distributes via unregistry

```
┌─────────────────┐     docker pussh      ┌─────────────────┐     uc image push     ┌─────────────────┐
│    CI/CD        │ ───────────────────▶  │  Central        │ ──────────────────▶   │    Workers      │
│  (GitHub Actions)│     (SSH tunnel)      │  Machine        │    (unregistry)       │                 │
│                 │                        │                 │                        │                 │
│ Builds image    │                        │ Has image in    │                        │ Receive image   │
│ Has SSH key to  │                        │ local Docker    │                        │ via unregistry  │
│ central only    │                        │ Has SSH keys to │                        │                 │
│                 │                        │ all workers     │                        │                 │
└─────────────────┘                        └─────────────────┘                        └─────────────────┘
```

### How unregistry Works

- Adds `docker pussh` command (push over SSH)
- Transfers only missing layers (like rsync for images)
- Each uncloudd includes unregistry - machines can push/pull from each other
- No external registry infrastructure needed

### CI/CD Workflow

**GitHub Actions Example:**

```yaml
name: Build and Deploy

on:
  push:
    branches: [main]

jobs:
  deploy:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4

      - name: Install docker-pussh
        run: |
          mkdir -p ~/.docker/cli-plugins
          curl -sSL https://raw.githubusercontent.com/psviderski/unregistry/main/docker-pussh \
            -o ~/.docker/cli-plugins/docker-pussh
          chmod +x ~/.docker/cli-plugins/docker-pussh

      - name: Setup SSH key
        run: |
          mkdir -p ~/.ssh
          echo "${{ secrets.CENTRAL_SSH_KEY }}" > ~/.ssh/deploy_key
          chmod 600 ~/.ssh/deploy_key
          cat >> ~/.ssh/config << EOF
          Host central
            HostName ${{ secrets.CENTRAL_HOST }}
            User root
            IdentityFile ~/.ssh/deploy_key
            StrictHostKeyChecking no
          EOF

      - name: Build and push to central
        run: |
          docker build -t myapp:${{ github.sha }} .
          docker pussh myapp:${{ github.sha }} central

      - name: Deploy via provisioner
        run: |
          curl -X POST "https://${{ secrets.MAESTRO_URL }}/v1/deploy" \
            -H "Authorization: Bearer ${{ secrets.MAESTRO_TOKEN }}" \
            -H "Content-Type: application/json" \
            -d '{
              "service": "myapp",
              "image": "myapp:${{ github.sha }}"
            }'
```

### CI/CD Secrets Required

| Secret | Purpose |
|--------|---------|
| `CENTRAL_SSH_KEY` | SSH private key to access central machine (for docker pussh) |
| `CENTRAL_HOST` | IP/hostname of central machine |
| `MAESTRO_TOKEN` | Admin token for provisioner daemon API |
| `MAESTRO_URL` | URL of provisioner daemon |

### Deploy API Endpoint

**Add to provisioner daemon API:**

```
POST /v1/deploy
```

**Request:**
```json
{
  "service": "myapp",
  "image": "myapp:abc123",
  "compose_file": "base64-encoded-compose.yaml"  // Optional, alternative to service+image
}
```

**Implementation:**
```go
func (d *Daemon) HandleDeploy(w http.ResponseWriter, r *http.Request) {
    var req DeployRequest
    json.NewDecoder(r.Body).Decode(&req)

    if req.ComposeFile != "" {
        // Write compose file, run uc deploy
        composePath := d.writeComposeFile(req.ComposeFile)
        d.runUC("deploy", "-f", composePath)
    } else {
        // Update specific service image
        // Either update compose and redeploy, or use uc service update
        d.runUC("service", "update", req.Service, "--image", req.Image)
    }
}
```

### Local Development (OrbStack)

For local dev on macOS with OrbStack:

```bash
# Option 1: docker pussh works with OrbStack VMs
docker build -t myapp:dev .
docker pussh myapp:dev my-vm.orb.local

# Option 2: Use OrbStack's file sharing + build on VM
orb push ./Dockerfile my-vm:/tmp/
orb -m my-vm docker build -t myapp:dev /tmp/
```

### Key Points

| Scenario | Image Transfer Method |
|----------|----------------------|
| CI/CD → Central | `docker pussh` (SSH tunnel, needs central's SSH key) |
| Central → Workers | `uc image push` or `uc deploy` (daemon has worker SSH keys) |
| Local dev (OrbStack) | `docker pussh` or `orb` commands |
| Between workers | unregistry peer-to-peer pull |

### Why No External Registry?

1. **Security:** Images never leave your infrastructure
2. **Simplicity:** No registry to maintain, no credentials to manage
3. **Efficiency:** Layer deduplication, only transfer what's needed
4. **Cost:** No registry hosting fees
5. **Air-gap friendly:** Works in isolated networks

---

## Appendix A: Development Commands

```bash
# Build all
make build

# Run tests
make test

# Run linter
make lint

# Format code
make fmt

# Run integration tests
make test-integration

# Build Docker images
make docker-build

# Run locally (daemon mode)
./bin/provisioner -mode daemon

# Run locally (client mode)
./bin/provisioner status
```

## Appendix B: Environment Variables

| Variable | Component | Description |
|----------|-----------|-------------|
| `LOG_LEVEL` | All | Logging level (debug, info, warn, error) |
| `DATA_DIR` | Daemon/Central | Data directory for SQLite |
| `DAEMON_URL` | Client | URL of provisioner daemon |
| `ADMIN_TOKEN` | Client/Daemon | Authentication token |
| `LISTEN_ADDR` | Daemon | HTTP listen address |
| `CENTRAL_URL` | Node collector | URL of central collector |
| `NODE_ID` | Node collector | Unique node identifier |
| `REPORT_INTERVAL` | Node collector | Metrics reporting interval |
| `HETZNER_TOKEN` | Daemon | Hetzner API token |
| `DIGITALOCEAN_TOKEN` | Daemon | DigitalOcean API token |

## Appendix C: Database ERD

```
┌─────────────┐     ┌─────────────┐     ┌─────────────┐
│  clusters   │────<│    pools    │────<│  machines   │
└─────────────┘     └─────────────┘     └─────────────┘
       │
       │
       ▼
┌─────────────────┐
│ reconcile_events│
└─────────────────┘

┌─────────────┐
│ api_tokens  │
└─────────────┘
```
