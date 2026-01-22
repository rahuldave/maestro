.PHONY: all build test lint fmt vet clean docker-build test-integration test-e2e

# Build settings
BINARY_DIR := bin
PROVISIONER_BINARY := $(BINARY_DIR)/provisioner
COLLECTOR_BINARY := $(BINARY_DIR)/collector
GO := go
GOFLAGS := -v

# Version info (can be overridden)
VERSION ?= $(shell git describe --tags --always --dirty 2>/dev/null || echo "dev")
COMMIT ?= $(shell git rev-parse --short HEAD 2>/dev/null || echo "unknown")
BUILD_TIME ?= $(shell date -u '+%Y-%m-%dT%H:%M:%SZ')
LDFLAGS := -ldflags "-X main.version=$(VERSION) -X main.commit=$(COMMIT) -X main.buildTime=$(BUILD_TIME)"

# Default target
all: lint test build

# Build binaries
build: $(PROVISIONER_BINARY) $(COLLECTOR_BINARY)

$(PROVISIONER_BINARY): $(shell find . -name '*.go' -type f)
	@mkdir -p $(BINARY_DIR)
	$(GO) build $(GOFLAGS) $(LDFLAGS) -o $@ ./cmd/provisioner

$(COLLECTOR_BINARY): $(shell find . -name '*.go' -type f)
	@mkdir -p $(BINARY_DIR)
	$(GO) build $(GOFLAGS) $(LDFLAGS) -o $@ ./cmd/collector

# Run tests
test:
	$(GO) test -v -race -cover ./...

# Run integration tests (requires -tags=integration)
test-integration:
	$(GO) test -v -race -tags=integration ./...

# Run e2e tests (requires credentials)
test-e2e:
	$(GO) test -v -tags=e2e ./tests/e2e/...

# Run linter
lint:
	golangci-lint run ./...

# Format code
fmt:
	$(GO) fmt ./...
	@command -v goimports >/dev/null 2>&1 && goimports -w . || true

# Run go vet
vet:
	$(GO) vet ./...

# Clean build artifacts
clean:
	rm -rf $(BINARY_DIR)
	$(GO) clean -cache -testcache

# Build Docker images
docker-build:
	docker build -t maestro-provisioner:$(VERSION) -f docker/provisioner.Dockerfile .
	docker build -t maestro-collector:$(VERSION) -f docker/collector.Dockerfile .

# Install development tools
tools:
	$(GO) install github.com/golangci/golangci-lint/cmd/golangci-lint@latest
	$(GO) install golang.org/x/tools/cmd/goimports@latest

# Run provisioner in daemon mode (development)
run-daemon:
	$(GO) run ./cmd/provisioner -mode daemon

# Run collector in central mode (development)
run-central:
	$(GO) run ./cmd/collector -mode central

# Show help
help:
	@echo "Maestro Makefile"
	@echo ""
	@echo "Usage:"
	@echo "  make all              - Run lint, test, and build"
	@echo "  make build            - Build binaries"
	@echo "  make test             - Run unit tests"
	@echo "  make test-integration - Run integration tests"
	@echo "  make test-e2e         - Run end-to-end tests"
	@echo "  make lint             - Run linter"
	@echo "  make fmt              - Format code"
	@echo "  make vet              - Run go vet"
	@echo "  make clean            - Clean build artifacts"
	@echo "  make docker-build     - Build Docker images"
	@echo "  make tools            - Install development tools"
	@echo "  make help             - Show this help"
