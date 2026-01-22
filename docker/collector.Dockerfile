# Build stage
FROM golang:1.23-alpine AS builder

WORKDIR /app

# Install build dependencies
RUN apk add --no-cache git ca-certificates tzdata

# Copy go mod files first for better caching
COPY go.mod go.sum* ./
RUN go mod download

# Copy source code
COPY . .

# Build binary
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o /collector ./cmd/collector

# Runtime stage
FROM alpine:3.19

WORKDIR /app

# Install runtime dependencies
RUN apk add --no-cache ca-certificates tzdata

# Copy binary from builder
COPY --from=builder /collector /usr/local/bin/collector

# Create data directory
RUN mkdir -p /var/lib/maestro

# Default environment
ENV DATA_DIR=/var/lib/maestro
ENV LOG_LEVEL=info
ENV REPORT_INTERVAL=30s

# Expose port (central mode)
EXPOSE 9090

# Note: Node mode needs docker socket mounted
# docker run -v /var/run/docker.sock:/var/run/docker.sock:ro ...

# Run as non-root user (except when docker socket needed)
RUN adduser -D -u 1000 maestro

ENTRYPOINT ["collector"]
CMD ["-mode", "central"]
