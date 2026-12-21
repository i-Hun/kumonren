#!/bin/sh
# The launcher speaks HTTP and Docker listens on a socket file. The bridge
# listens only inside this container.
set -eu
socat TCP-LISTEN:2375,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:/var/run/docker.sock &
exec /app/entrypoint.sh run
