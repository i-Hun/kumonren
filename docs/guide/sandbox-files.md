# Files a command can touch

A command of an agent runs in a sandbox. The two drivers do not limit files in the same way.

| | Docker (OpenShell) | Kubernetes |
| --- | --- | --- |
| Writes | `/sandbox`, `/tmp`, `/dev/null` | `/sandbox`, `/tmp`, `/dev/null`, `/dev/shm`, `/dev/mqueue` |
| Reads | `/sandbox`, `/tmp` and `/bin`, `/usr`, `/lib`, `/lib64`, `/etc`, `/proc`, `/dev/urandom` | every file that the file permissions of the image let its user read |

`/dev/shm` and `/dev/mqueue` are memory of the pod and go with it. In Kubernetes, do not put anything into a sandbox image that a command must not read.
