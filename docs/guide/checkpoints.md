# Checkpoints of your files

Before your agent changes files in its sandbox, Kumonren saves them. This holds for your own agent; the files of a team agent go with each turn.

Open a conversation and choose **Checkpoints**. There is one for each turn that was about to change something, with its time and the start of your message. Choose one to see which files differ now and how.

**Restore** puts the files back as they were. It asks first, and saves the current files as another checkpoint, so you can undo it. What that checkpoint cannot hold, such as a file grown to 8 MiB, is not deleted: it is moved to `.kumonren-checkpoints/replaced/` in your sandbox. With too many files to save, files added since also stay, and there is nothing to undo from the list. All your conversations share one sandbox: a restore also takes back what other conversations changed since. It waits until no turn of yours runs.

Not saved, and left as they are by a restore: files that were then 8 MiB or more or could not be read, repositories' `.git` directories, and dependency and build directories such as `node_modules`, `.venv` and `target`. A sandbox with too many files gets no checkpoint.

Programs use `GET /api/v1/sessions/{name}/checkpoints`, `GET .../checkpoints/{id}` and `POST .../checkpoints/{id}/restore` with a person's sign-in, not with a key.
