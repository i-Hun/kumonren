# Run commands on a host over SSH

The launcher can keep the sandboxes of agents on one Linux host that it reaches over SSH. Approvals and Stop work as with Docker or Kubernetes. It is weaker than both: no network, no limits for one sandbox and no seccomp filter. Use a host that holds nothing else.

## The host

It needs `bash`, coreutils, util-linux, `bubblewrap` 0.8 or later, an SSH server with an ed25519 host key, and user namespaces for ordinary users. Ubuntu 23.10 and later bars them by default: the sysctl is `kernel.apparmor_restrict_unprivileged_userns`. On Debian or Ubuntu, as root, from a checkout of this repository:

```sh
apt-get install -y bubblewrap util-linux openssh-server
install -m 755 deploy/sandbox/run-command.sh /usr/local/bin/run-command.sh
useradd --create-home --shell /bin/sh kumonren
install -d -o kumonren -g kumonren -m 700 /var/lib/kumonren-sandboxes /home/kumonren/.ssh
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub   # note the SHA256:… fingerprint
```

Commands see the programs of this host, so install there what the agents need: Python, compilers and so on. They cannot download any.

If the host ends the processes of an account when its session ends (`KillUserProcesses=yes` of systemd), turn that off for this account, or every sandbox stops after each step.

## The launcher

Make a key without a passphrase, as `id_ed25519`, and put its public half into `/home/kumonren/.ssh/authorized_keys` on the host, with `restrict` in front of it. Give the launcher the directory of the private key, readable by its user (10001 in our image) and nobody else.

| Variable | |
|---|---|
| `SANDBOX_DRIVER` | `ssh` |
| `SANDBOX_SSH_HOST` | name or address of the host |
| `SANDBOX_SSH_PORT` | `22` |
| `SANDBOX_SSH_USER` | `kumonren` |
| `SANDBOX_SSH_KEYS` | directory with `id_ed25519` |
| `SANDBOX_SSH_HOST_KEY` | the fingerprint, `SHA256:…` |
| `SANDBOX_SSH_ROOT` | `/var/lib/kumonren-sandboxes` |

Leave `SANDBOX_HOSTS`, `SANDBOX_IMAGES`, `SANDBOX_SIZES`, `SANDBOX_MEMORY_MB`, `SANDBOX_CPUS` and `SANDBOX_DISK_GB` empty: the launcher does not start with them. `SANDBOX_IDLE_SECONDS` works as usual and stops the programs of an idle sandbox. The Compose file and the Helm chart have no setting for this driver yet: set the variables of the launcher yourself.

`/readyz` of the launcher fails while the host is not reached or shows another key. The log says why.

## Check it

`deploy/ssh-smoke.sh` runs the launcher against a throwaway host in a container and tries what a sandbox may and may not do. It needs Docker and `jq`.
