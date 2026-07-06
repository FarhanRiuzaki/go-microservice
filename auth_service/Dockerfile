# Stage 1: Build
FROM golang:1.25.6-alpine AS builder

WORKDIR /app

# Layer dependency dipisah: cuma invalid kalau go.mod/go.sum berubah,
# jadi ubah source code tidak mengulang download dependency
COPY go.mod go.sum ./
RUN go mod download

COPY . .
RUN CGO_ENABLED=0 go build -o /app/server cmd/main.go

# Stage 2: Runtime — cuma binary + file runtime, tanpa Go toolchain
FROM alpine:3.21

# curl dipakai healthcheck docker-compose
RUN apk add --no-cache curl ca-certificates && \
    adduser --disabled-password --gecos '' gouser

WORKDIR /home/gouser/project

COPY --from=builder --chown=gouser:gouser /app/server ./build/server
# .env.example sebagai default dalam image (tanpa secret asli);
# nilai sebenarnya di-override lewat env vars (docker compose env_file / orchestrator).
# keys/ TIDAK di-bake ke image — mount sebagai volume/secret saat runtime.
COPY --from=builder --chown=gouser:gouser /app/.env.example ./.env

USER gouser

ENV SERVER_PORT=8000

EXPOSE 8000

CMD ["./build/server"]
