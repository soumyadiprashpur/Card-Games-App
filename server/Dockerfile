# Game server image (AOT-compiled). Build from the REPO ROOT so the path
# dependency packages/engine_29 is in the context:
#
#   docker build -f server/Dockerfile -t cardgame-server .
#
# Multi-arch: dart:stable and debian:bookworm-slim are published for
# linux/amd64 and linux/arm64. On the Oracle ARM VM just build there, or
# cross-build from a PC with:
#   docker buildx build --platform linux/arm64 -f server/Dockerfile -t cardgame-server .
# (dart compile exe targets the platform it runs on, so buildx runs the
# build stage under emulation for arm64; slower, but correct.)
#
# Run (plain ws/http on PORT; Caddy in front terminates TLS for wss://):
#   docker run -p 8080:8080 -e STORE=memory -e AUTH_MODE=dev cardgame-server
#   docker run -p 127.0.0.1:8080:8080 -v cardgame-data:/data \
#     -e STORE=sqlite -e TRUST_PROXY=1 cardgame-server

FROM dart:stable AS build
WORKDIR /src
# Resolve dependencies first (cached while pubspecs are unchanged).
COPY packages/engine_29/pubspec.yaml packages/engine_29/
COPY server/pubspec.yaml server/pubspec.lock server/
WORKDIR /src/server
RUN dart pub get
COPY packages/engine_29 /src/packages/engine_29
COPY server /src/server
RUN dart pub get --offline \
 && mkdir -p /out \
 && dart compile exe bin/server.dart -o /out/server

FROM debian:bookworm-slim
# libsqlite3 for STORE=sqlite (package:sqlite3 loads it at runtime).
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates libsqlite3-0 \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 app \
 && mkdir -p /data && chown app /data
COPY --from=build /out/server /app/server
USER app
WORKDIR /data
ENV PORT=8080 \
    STORE=memory \
    SQLITE_PATH=/data/cardgame.db
EXPOSE 8080
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
  CMD ["bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/${PORT} && printf 'GET /healthz HTTP/1.0\r\n\r\n' >&3 && grep -q '200' <&3"]
ENTRYPOINT ["/app/server"]
