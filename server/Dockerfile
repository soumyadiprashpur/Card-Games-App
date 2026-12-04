# Game server image (AOT-compiled, `dart build cli` bundle). Build from the REPO ROOT so the path
# dependency packages/engine_29 is in the context:
#
#   docker build -f server/Dockerfile -t cardgame-server .
#
# Multi-arch: dart:stable and debian:bookworm-slim are published for
# linux/amd64 and linux/arm64. On the Oracle ARM VM just build there, or
# cross-build from a PC with:
#   docker buildx build --platform linux/arm64 -f server/Dockerfile -t cardgame-server .
# (dart build cli targets the platform it runs on, so buildx runs the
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
# `dart build cli`, not `dart compile exe`: it bundles the native SQLite
# library from package:sqlite3's build hook (bundle/bin/server +
# bundle/lib/libsqlite3.so). The hook downloads a sha256-pinned prebuilt
# SQLite during the build, so the build needs internet access.
RUN dart pub get --offline \
 && dart build cli -t bin/server.dart -o /out

FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 && useradd --system --uid 10001 app \
 && mkdir -p /data && chown app /data
COPY --from=build /out/bundle /app
USER app
WORKDIR /data
ENV PORT=8080 \
    STORE=memory \
    SQLITE_PATH=/data/cardgame.db
EXPOSE 8080
STOPSIGNAL SIGTERM
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s \
  CMD ["bash", "-c", "exec 3<>/dev/tcp/127.0.0.1/${PORT} && printf 'GET /healthz HTTP/1.0\r\n\r\n' >&3 && grep -q '200' <&3"]
ENTRYPOINT ["/app/bin/server"]
