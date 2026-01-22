# Maestro

A VM provisioning and monitoring system built on [Uncloud](https://uncloud.run/).

## Overview

Maestro provides a simple way to provision VMs across cloud providers and manage them as an Uncloud cluster. It consists of two binaries:

- **provisioner** - VM provisioning, cluster management, and web UI
- **collector** - Metrics collection from nodes and containers

## Status

**Under Development** - Not ready for production use.

## Documentation

- [Implementation Plan](docs/implementation_plan.md) - Detailed development roadmap
- [Preliminary Spec](docs/prelim_spec.md) - Original specification
- [Development Guide](CLAUDE.md) - Development workflow and conventions

## Quick Start

```bash
# Install dependencies
make tools

# Build
make build

# Run tests
make test

# Run linter
make lint
```

## Supported Providers

- Hetzner Cloud
- DigitalOcean

## License

TBD
