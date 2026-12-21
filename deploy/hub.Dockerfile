# Hub image. Build from the repository root: docker build -f deploy/hub.Dockerfile .
FROM erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b AS build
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
COPY apps/hub /src/apps/hub
WORKDIR /src/apps/hub
RUN gleam export erlang-shipment

FROM erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b
RUN adduser -D -u 10001 kumoren
COPY --from=build /src/apps/hub/build/erlang-shipment /app
USER 10001
ENV BIND=0.0.0.0 PORT=4000
EXPOSE 4000
ENTRYPOINT ["/app/entrypoint.sh", "run"]
