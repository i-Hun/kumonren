# Two images: `launcher` starts sandboxes, `sandbox` is what it starts.
# Build from the repository root:
#   docker build -f deploy/sandbox.Dockerfile --target launcher .
FROM erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b AS gleam
ARG GLEAM_VERSION=1.19.2
RUN set -eu; \
    arch="$(uname -m)"; \
    case "$arch" in \
      x86_64) sum=2ba2afb66ca9f6dcc01a4a6e9169b6942963bad6483bec9571ddc078cfe6f41f ;; \
      aarch64) sum=d1d1a9d53f6b317c0563a4806873c8ccace54291ead023373728af379402d4f1 ;; \
      *) echo "unsupported architecture: $arch" >&2; exit 1 ;; \
    esac; \
    wget -q -O /tmp/gleam.tar.gz "https://github.com/gleam-lang/gleam/releases/download/v${GLEAM_VERSION}/gleam-v${GLEAM_VERSION}-${arch}-unknown-linux-musl.tar.gz"; \
    echo "$sum  /tmp/gleam.tar.gz" | sha256sum -c -; \
    tar -xzf /tmp/gleam.tar.gz -C /usr/local/bin gleam
COPY packages /src/packages

FROM gleam AS build-launcher
COPY apps/launcher /src/apps/launcher
WORKDIR /src/apps/launcher
RUN gleam export erlang-shipment

FROM gleam AS build-runner
COPY apps/runner /src/apps/runner
WORKDIR /src/apps/runner
RUN gleam export erlang-shipment

FROM erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b AS launcher
RUN apk add --no-cache socat
COPY --from=build-launcher /src/apps/launcher/build/erlang-shipment /app
COPY deploy/sandbox/start-launcher.sh /start-launcher.sh
ENV BIND=0.0.0.0 PORT=4100 DOCKER_ADDRESS=http://127.0.0.1:2375
ENTRYPOINT ["/start-launcher.sh"]

FROM erlang:29.2-slim@sha256:bef861ec135904f9e0e3db5544764ae70e2b537c0ca2eb6cab24f19365497288 AS sandbox
# Tools for the model. Whatever it installs itself goes to /work.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
      ca-certificates curl diffutils file git jq less patch procps python3 python3-venv ripgrep unzip zip \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --uid 10001 --home-dir /work --no-create-home --shell /bin/bash agent \
    && install -d -o agent -g agent /work
COPY --from=build-runner /src/apps/runner/build/erlang-shipment /app
COPY deploy/sandbox/run-command.sh /usr/local/bin/run-command.sh
USER 10001
WORKDIR /work
ENV HOME=/work BIND=0.0.0.0 PORT=8080 WORK_DIRECTORY=/work \
    RUN_COMMAND=/usr/local/bin/run-command.sh ERL_CRASH_DUMP=/dev/null
HEALTHCHECK --interval=1s --timeout=2s --retries=30 \
  CMD ["curl", "-fsS", "-o", "/dev/null", "http://127.0.0.1:8080/healthz"]
ENTRYPOINT ["/app/entrypoint.sh", "run"]
