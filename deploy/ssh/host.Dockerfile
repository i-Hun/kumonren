# A host for SANDBOX_DRIVER=ssh, for deploy/ssh-smoke.sh. It shows what a real
# host needs; docs/guide/ssh-sandbox.md says how to set one up. Build from the
# repository root.
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    bubblewrap openssh-server util-linux && rm -rf /var/lib/apt/lists/* /etc/ssh/ssh_host_*
COPY deploy/sandbox/run-command.sh /usr/local/bin/run-command.sh
RUN useradd --create-home --shell /bin/sh kumonren \
    && install -d -o kumonren -g kumonren -m 700 \
      /home/kumonren/.ssh /var/lib/kumonren-sandboxes \
    && mkdir -p /run/sshd && chmod 755 /usr/local/bin/run-command.sh
CMD ["sh", "-c", "ssh-keygen -A && exec /usr/sbin/sshd -D -e"]
