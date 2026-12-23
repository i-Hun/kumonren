# Image of one application of apps/. Build from the repository root:
#   docker build -f deploy/app.Dockerfile --build-arg APP=hub .
# Elixir is needed only to build packages written in it.
FROM elixir:1.20.5-otp-29-alpine@sha256:abe52639bd088d302f8ee0ffdea81cc4d4e9323394292f286f031bb42d37ddaa AS build
RUN mix local.hex 2.8.0 --force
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
ARG APP
COPY apps/${APP} /src/apps/${APP}
WORKDIR /src/apps/${APP}
# Compose builds three apps at once. Share downloads without racing the Hex rate limit.
RUN --mount=type=cache,target=/root/.cache/gleam,sharing=locked \
    gleam export erlang-shipment && mv build/erlang-shipment /app

FROM erlang:29.2-alpine@sha256:463b431546b7383020e41774206aaa72b08317ed825b8c1cfc161dcaf8c4b32b
RUN adduser -D -u 10001 kumoren
COPY --from=build /app /app
USER 10001
# Without +Q Erlang sizes its port table by the limit of open files. Kubernetes
# nodes often set none, and an idle application then takes 2 GB.
ENV BIND=0.0.0.0 ERL_FLAGS="+Q 65536"
ENTRYPOINT ["/app/entrypoint.sh", "run"]
