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
RUN CGO_ENABLED=0 GOOS=linux go build -ldflags="-w -s" -o /provisioner ./cmd/provisioner

# Runtime stage
FROM alpine:3.19

WORKDIR /app

# Install runtime dependencies
RUN apk add --no-cache ca-certificates tzdata

# Copy binary from builder
COPY --from=builder /provisioner /usr/local/bin/provisioner

# Create data directory
RUN mkdir -p /var/lib/maestro

# Default environment
ENV DATA_DIR=/var/lib/maestro
ENV LOG_LEVEL=info

# Expose port
EXPOSE 8080

# Run as non-root user
RUN adduser -D -u 1000 maestro
USER maestro

ENTRYPOINT ["provisioner"]
CMD ["-mode", "daemon"]
