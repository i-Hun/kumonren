# Files a command can touch

A command of an agent runs in a sandbox: a container on Docker, a pod on Kubernetes. Both limit files in the same way.

| | |
| --- | --- |
| Writes | `/sandbox`, `/tmp`, `/dev/null`, `/dev/shm`, `/dev/mqueue` |
| Reads | every file that file permissions let its user read: of the image, of the volumes, in `/proc` and `/sys` |

So do not put anything into a sandbox image that a command must not read. Nothing of the computer is mounted.

`/sandbox` stays until the sandbox is removed. `/tmp` goes at each stop. `/dev/shm` and `/dev/mqueue` are memory of the sandbox and go with it.

On Docker the files are in the volume `<project>-sandbox-<name>`, where the project is `kumonren` unless you chose another. There is no limit of its size.

For a second wall between the kernel and what an agent runs, install [gVisor](https://gvisor.dev) for Docker and set `SANDBOX_RUNTIME=runsc` in `.env`. Running sandboxes get it at their next start. Kubernetes has [a setting of its own](install.md).

## Sandboxes of release 0.2.0

Release 0.2.0 ran sandboxes on Docker through OpenShell, which limited them more in two ways. With Landlock a command could read only `/sandbox`, `/tmp`, `/etc`, `/proc` and the directories of programs, and could not write to `/dev/shm` or `/dev/mqueue`; now only file permissions decide. And fewer system calls were allowed than in Docker's own list, which holds now. If you need more than that, use gVisor as above.

The first start after the update finds the old volume, mounts it and notes its name in a label of the new one. Nothing is copied or deleted.

Only the old containers, `openshell-default--…`, say which volume belongs to which sandbox. Keep them until each sandbox has started once; then they may go. If they went earlier, the sandbox starts empty and its old volume, `openshell-workspace-…`, is still there. Look into the volumes, stop the sandbox and copy the right one:

```sh
docker volume ls --filter label=openshell.ai/storage-role=workspace
docker run --rm -v openshell-workspace-OLD:/from:ro alpine ls -la /from
docker rm --force --volumes kumonren-sandbox-NAME
docker run --rm -v openshell-workspace-OLD:/from:ro -v kumonren-sandbox-NAME:/to alpine cp -a /from/. /to/
```
