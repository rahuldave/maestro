# Maestro - Development Guide

> This file contains essential information for developing the Maestro project.

## Project Overview

Maestro is a VM provisioning and monitoring system built on **Uncloud**. It consists of two Go binaries:

- **provisioner** - VM provisioning, cluster management, UI/API (client + daemon modes)
- **collector** - Metrics collection and aggregation (node + central modes)

## Quick Links

- **Implementation Plan:** [`docs/implementation_plan.md`](docs/implementation_plan.md)
- **Preliminary Spec:** [`docs/prelim_spec.md`](docs/prelim_spec.md)
- **Uncloud Docs:** https://uncloud.run/docs/

---

## Implementation Phases

```
Phase 0:   Project Foundation ✓ (done)
Phase 1:   Core Infrastructure (config, logging, DB, provider interface)
Phase 2A:  OrbStack Provider (no SSH - for local testing)
Phase 3:   Collector Binary (node + central modes)
Phase 4:   Provisioner Binary (client + daemon + bootstrap)
Phase 4.5: Integration Testing with OrbStack
Phase 2B:  SSH Infrastructure + DigitalOcean Provider
Phase 2C:  Hetzner Provider
Phase 5:   Web UI
Phase 6:   E2E Testing (all providers)
Phase 7:   Documentation & Release
Post-MVP:  uc Command Proxy (/v1/uc endpoint)
```

> **Why this order?** OrbStack doesn't need SSH, so we build and test core binaries first, then add SSH complexity for cloud providers.

---

## Uncloud Reference

Maestro uses [Uncloud](https://uncloud.run/) as its container orchestration substrate.

### What is Uncloud?

Uncloud is a lightweight, decentralized container orchestration tool that:

- Creates a **WireGuard mesh network** between Docker hosts
- Provides **automatic HTTPS** via Caddy reverse proxy
- Uses **peer-to-peer state sync** (no central control plane)
- Supports **Docker Compose** deployment format

### Key Uncloud Concepts

| Concept | Description |
|---------|-------------|
| Machine | A Docker host in the cluster |
| WireGuard Mesh | Encrypted overlay network connecting all machines |
| Corrosion | CRDT-based distributed SQLite for cluster state |
| Caddy | Reverse proxy for ingress with auto TLS |
| Global Service | Runs one container per machine (`deploy.mode: global`) |

### Uncloud CLI Commands Used

```bash
# Initialize first machine (creates cluster)
uc machine init root@<ip>

# Add machine to existing cluster
uc machine add root@<ip>

# Deploy services from compose file
uc deploy -f compose.yaml

# Run a service with HTTPS publishing
uc run -p domain.com:8080/https image:tag

# Run on specific machine
uc run -m <machine-name> image:tag

# List services
uc ls

# Scale service
uc scale <service> <replicas>
```

### Uncloud Architecture

```
Each machine runs:
├── uncloudd (daemon) - gRPC API over SSH
├── WireGuard - mesh networking
├── Corrosion - distributed state DB
└── Caddy - reverse proxy (if enabled)

Networking:
- Machine 1: 10.210.0.0/24
- Machine 2: 10.210.1.0/24
- Machine N: 10.210.N.0/24
- Containers get unique IPs for direct cross-machine communication
```

### Important Uncloud Behaviors

1. **No auto-rescheduling** - If a machine fails, containers don't auto-migrate
2. **Global services need redeploy** - After adding machines, run `uc deploy` again for globals
3. **Imperative model** - Commands execute immediately, no background reconciliation
4. **SSH-based management** - All operations go through SSH to any cluster machine

### Uncloud Integration from Daemon

The provisioner-daemon runs `uc` commands via CLI (not Go API):

```go
// Connect to local uncloudd via unix socket
cmd := exec.Command("uc",
    "--connect", "unix:///var/run/uncloud.sock",
    "machine", "add",
    "-i", "/var/lib/maestro/ssh/daemon_key",
    "root@worker-ip",
)
```

**SSH Key Model:**
- **Bootstrap:** Laptop's SSH key used to access first machine
- **Post-bootstrap:** Daemon generates its own keypair (never leaves cluster)
- Daemon's public key injected into worker VMs during creation

### uc Command Exposure (Option C - Hybrid)

**MVP:** Daemon handles provisioning commands directly:
- `uc machine add` - join machines to cluster
- `uc deploy` - deploy collectors globally

**Post-MVP:** Generic proxy endpoint for other commands:
```
POST /v1/uc
{"command": ["logs", "-f", "myservice"], "stream": true}
```

| MVP (direct) | Post-MVP (via /v1/uc) |
|--------------|----------------------|
| `machine add` | `logs`, `exec` |
| `deploy` | `scale`, `ls`, `ps` |
| | `inspect`, `volume` |

**Security:** Commands validated via allowlist/blocklist before execution.

---

## OrbStack Reference (Local Development)

[OrbStack](https://orbstack.dev/) is used for local development and testing on macOS.

### Why OrbStack?

- Lightweight Linux VMs (faster than Docker Desktop)
- No SSH key management needed
- Synchronous VM creation
- JSON API for automation

### OrbStack CLI Commands

```bash
# Create VM (synchronous - returns when ready)
orb create ubuntu:24.04 my-vm

# Delete VM
orb delete my-vm

# Get VM info (includes IP address)
orb info my-vm --format json

# List all VMs
orb list --format json

# Run command on VM (no SSH needed!)
orb -m my-vm uname -a

# SSH access (automatic, no setup)
ssh my-vm.orb.local
```

### OrbStack JSON Output

```bash
$ orb info my-vm --format json
{
  "record": {
    "id": "...",
    "name": "my-vm",
    "image": {"distro": "ubuntu", "version": "24.04", "arch": "arm64"},
    "state": "running"
  },
  "ip4": "192.168.x.x",
  "ip6": "..."
}
```

### Key Differences from Cloud Providers

| Feature | OrbStack | Hetzner/DO |
|---------|----------|------------|
| SSH Keys | Automatic | Must inject public key |
| API Token | Not needed | Required |
| VM Creation | Synchronous | Synchronous (we wait) |
| Run Commands | `orb -m vm cmd` | SSH |
| Networking | `vm.orb.local` | Public IP |

---

## Image Deployment (No External Registry)

We use [unregistry](https://github.com/psviderski/unregistry) to deploy images without Docker Hub/GHCR.

### Two-Hop Distribution

```
CI/CD ──docker pussh──▶ Central Machine ──uc image push──▶ Workers
         (SSH)              (has image)        (unregistry)
```

### CI/CD Flow

```bash
# 1. Build image in CI
docker build -t myapp:$SHA .

# 2. Push to central machine (SSH tunnel, only missing layers)
docker pussh myapp:$SHA root@central-machine

# 3. Call provisioner API to deploy
curl -X POST https://maestro.example.com/v1/deploy \
  -H "Authorization: Bearer $TOKEN" \
  -d '{"service": "myapp", "image": "myapp:'$SHA'"}'
```

### CI/CD Secrets Needed

| Secret | Purpose |
|--------|---------|
| `CENTRAL_SSH_KEY` | SSH key to central machine (for `docker pussh`) |
| `MAESTRO_TOKEN` | Admin token for provisioner API |

### Local Dev (OrbStack)

```bash
docker build -t myapp:dev .
docker pussh myapp:dev my-vm.orb.local
```

### Why No External Registry?

- Images never leave your infrastructure
- No registry to maintain or pay for
- Layer deduplication (only transfers missing layers)
- Works in air-gapped networks

---

## Development Workflow

### Prerequisites

- Go 1.23+ (`go version`)
- golangci-lint (`brew install golangci-lint`)
- Docker (for building images)
- Make
- OrbStack (for local testing on macOS) - `brew install orbstack`

### Standard Commands

```bash
# Format code
make fmt

# Run linter (MUST pass before commits)
make lint

# Run all tests
make test

# Build binaries
make build

# Run integration tests
make test-integration

# Full check (lint + test + build)
make all
```

### Before Every Commit

```bash
make fmt && make lint && make test
```

### Code Style

- Follow standard Go conventions
- All exported functions/types must have godoc comments
- Use structured logging (slog)
- Error messages should be lowercase, no trailing punctuation
- Wrap errors with context: `fmt.Errorf("failed to create VM: %w", err)`

---

## Testing Requirements

**Every phase MUST include tests before moving to the next phase.**

### Test Types

| Type | Location | Purpose |
|------|----------|---------|
| Unit | `*_test.go` | Test individual functions |
| Integration | `*_integration_test.go` | Test component interactions |
| E2E | `tests/e2e/` | Full system tests |

### Test Conventions

```go
// Unit test example
func TestCreateVM(t *testing.T) {
    // Arrange
    provider := NewMockProvider()

    // Act
    vm, err := provider.CreateVM(ctx, req)

    // Assert
    require.NoError(t, err)
    assert.Equal(t, "running", vm.Status)
}

// Table-driven test example
func TestVMStatus(t *testing.T) {
    tests := []struct {
        name     string
        input    string
        expected VMStatus
    }{
        {"running", "active", VMStatusRunning},
        {"stopped", "off", VMStatusStopped},
    }

    for _, tt := range tests {
        t.Run(tt.name, func(t *testing.T) {
            got := parseStatus(tt.input)
            assert.Equal(t, tt.expected, got)
        })
    }
}
```

### Integration Test Tags

```go
//go:build integration

package mypackage_test

func TestIntegration(t *testing.T) {
    // Requires external services
}
```

Run with: `go test -tags=integration ./...`

### Test Coverage Target

- Minimum 70% coverage for business logic
- 100% coverage for critical paths (bootstrap, reconciliation)

---

## Documentation Requirements

**Every phase MUST include documentation before moving to the next phase.**

### Required Documentation

| Phase | Documentation |
|-------|---------------|
| Phase 0 | README.md, basic architecture |
| Phase 1 | `docs/architecture.md`, `docs/configuration.md` |
| Phase 2 | `docs/providers.md` |
| Phase 3 | `docs/collector.md`, `docs/collector-api.md` |
| Phase 4 | `docs/provisioner.md`, `docs/provisioner-api.md`, `docs/cli.md` |
| Phase 5 | `docs/ui.md` |
| Phase 6 | `docs/testing.md` |
| Phase 7 | Complete all docs, troubleshooting guide |

### Godoc Standards

```go
// Package provider defines the cloud provider interface for VM management.
package provider

// Provider is the interface that cloud providers must implement.
// It provides methods for creating, deleting, and managing virtual machines.
type Provider interface {
    // CreateVM creates a new virtual machine with the given configuration.
    // It returns the created VM or an error if creation fails.
    CreateVM(ctx context.Context, req CreateVMRequest) (*VM, error)

    // DeleteVM deletes the virtual machine with the given ID.
    DeleteVM(ctx context.Context, id string) error
}
```

### API Documentation Format

```markdown
## POST /v1/pools/{pool}/scale

Scale a pool to the desired number of replicas.

### Request

```json
{
  "desired": 10
}
```

### Response

```json
{
  "pool": "workers",
  "previous": 3,
  "desired": 10,
  "status": "scaling"
}
```

### Errors

| Code | Description |
|------|-------------|
| 400 | Invalid desired count |
| 404 | Pool not found |
```

---

## Phase Checklist

Use this checklist for each implementation phase:

### Before Starting Phase N

- [ ] Phase N-1 tests passing
- [ ] Phase N-1 documentation complete
- [ ] Phase N-1 code reviewed

### During Phase N

- [ ] Write tests alongside code (TDD preferred)
- [ ] Run `make lint` frequently
- [ ] Update documentation as you go
- [ ] Commit logical units of work

### Completing Phase N

- [ ] All tests passing (`make test`)
- [ ] Lint passing (`make lint`)
- [ ] Documentation complete
- [ ] Code coverage acceptable
- [ ] Manual testing done (if applicable)

---

## Project Structure

```
maestro/
├── cmd/
│   ├── provisioner/       # provisioner entry point
│   └── collector/         # collector entry point
├── internal/
│   ├── config/            # configuration
│   ├── database/          # SQLite layer
│   ├── provider/          # cloud providers
│   │   ├── orbstack/      # local dev (macOS)
│   │   ├── hetzner/
│   │   └── digitalocean/
│   ├── ssh/               # SSH key management & executor
│   ├── provisioner/       # provisioner logic
│   │   ├── client/
│   │   ├── daemon/
│   │   ├── bootstrap/
│   │   └── api/
│   ├── collector/         # collector logic
│   │   ├── node/
│   │   ├── central/
│   │   └── api/
│   ├── uncloud/           # uncloud integration
│   ├── metrics/           # metrics types
│   └── ui/                # web UI
├── pkg/                   # public packages
├── docs/                  # documentation
├── scripts/               # utility scripts
├── migrations/            # SQL migrations
├── docker/                # Dockerfiles
├── tests/                 # integration/e2e tests
├── go.mod
├── Makefile
├── CLAUDE.md              # this file
└── README.md
```

---

## Common Tasks

### Adding a New Provider

1. Create `internal/provider/<name>/` directory
2. Implement `provider.Provider` interface
3. Add to factory in `internal/provider/factory.go`
4. Write unit tests with mocked API client
5. Write integration tests (require credentials)
6. Document in `docs/providers.md`

### Adding a New API Endpoint

1. Add handler in `internal/provisioner/api/`
2. Register route in router
3. Add client method in `internal/provisioner/client/`
4. Write tests
5. Document in `docs/provisioner-api.md`

### Adding a New CLI Command

1. Add command in `cmd/provisioner/`
2. Implement via client (proxy to daemon)
3. Write tests
4. Document in `docs/cli.md`

### Modifying Database Schema

1. Create new migration in `migrations/<component>/`
2. Update relevant structs
3. Test migration up/down
4. Document schema changes

---

## Environment Variables

| Variable | Component | Required | Description |
|----------|-----------|----------|-------------|
| `LOG_LEVEL` | All | No | debug, info, warn, error (default: info) |
| `DATA_DIR` | Daemon/Central | No | Data directory (default: /var/lib/maestro) |
| `DAEMON_URL` | Client | Yes | Provisioner daemon URL |
| `ADMIN_TOKEN` | Client/Daemon | Yes | Authentication token |
| `HETZNER_TOKEN` | Daemon | Cond. | Hetzner API token |
| `DIGITALOCEAN_TOKEN` | Daemon | Cond. | DigitalOcean API token |
| `CENTRAL_URL` | Node Collector | Yes | Central collector URL |
| `REPORT_INTERVAL` | Node Collector | No | Reporting interval (default: 30s) |

---

## Troubleshooting

### Lint Failures

```bash
# See specific errors
golangci-lint run --verbose

# Auto-fix formatting
make fmt
```

### Test Failures

```bash
# Run specific test with verbose output
go test -v -run TestName ./path/to/package

# Run with race detector
go test -race ./...
```

### Build Failures

```bash
# Check dependencies
go mod tidy
go mod verify

# Clear build cache
go clean -cache
```

---

## Resources

- [Uncloud Documentation](https://uncloud.run/docs/)
- [Uncloud GitHub](https://github.com/psviderski/uncloud)
- [Go Package Docs](https://pkg.go.dev/github.com/psviderski/uncloud)
- [OrbStack Documentation](https://docs.orbstack.dev/)
- [OrbStack Machine Commands](https://docs.orbstack.dev/machines/commands)
- [Hetzner Cloud API](https://docs.hetzner.cloud/)
- [DigitalOcean API](https://docs.digitalocean.com/reference/api/)
