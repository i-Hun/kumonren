# Files a command can touch

A command of an agent runs in a sandbox. The two drivers do not limit files in the same way.

| | Docker (OpenShell) | Kubernetes |
| --- | --- | --- |
| Writes | `/sandbox`, `/tmp`, `/dev/null` | `/sandbox`, `/tmp`, `/dev/null`, `/dev/shm`, `/dev/mqueue` |
| Reads | `/sandbox`, `/tmp`, `/bin`, `/usr`, `/lib`, `/lib64`, `/etc`, `/proc`, `/dev/urandom` | every file that file permissions let its user read: of the image, of the volumes, in `/proc` and `/sys` |

OpenShell adds reads of its own: the certificates of its supervisor under `/run/openshell-supervisor-ca` and, with at least one listed host, `/app` and `/var/log` where the image has them.

`/dev/shm` and `/dev/mqueue` are memory of the pod and go with it. In Kubernetes, do not put anything into a sandbox image that a command must not read.
