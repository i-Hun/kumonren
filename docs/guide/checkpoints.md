# Checkpoints of your files

Before your agent changes files in its sandbox, Kumonren saves them, and again about every ten minutes while it goes on changing them. This holds for your own agent, also when it works on a card. A sandbox of one turn, such as that of a team agent, has none: its files go with the turn.

Open a conversation and choose **Checkpoints**. There is one for the start of each turn that was about to change something, and more for a long turn, each with its time and the start of your message. Choose one to see which files differ now and how.

**Restore** puts the files back as they were. It asks first, and saves the current files as another checkpoint, so you can undo it. What that checkpoint cannot hold, such as a file grown to 8 MiB, is not deleted: it is moved to `.kumonren-checkpoints/replaced/` in your sandbox. With too many files to save, files added since also stay, and there is nothing to undo from the list.

Your conversations share one sandbox: a restore also takes back what others of them changed since. It waits until no turn of yours runs there. An open personal card has files of its own, so its conversation lists and restores only those, until the card is closed.

Up to 50 checkpoints are kept in a sandbox. Of those taken during turns the newest twelve stay, and before them one for each hour; the starts of recent turns are kept longer.

Not saved, and left as they are by a restore: files that were then 8 MiB or more or could not be read, repositories' `.git` directories, and dependency and build directories such as `node_modules`, `.venv` and `target`. A sandbox with more than 20,000 files or 512 MiB to save gets no checkpoint. The work goes on, and the list shows when nothing was saved and why.

Programs use `GET /api/v1/sessions/{name}/checkpoints`, `GET .../checkpoints/{id}` and `POST .../checkpoints/{id}/restore` with a person's sign-in, not with a key. An `id` has no meaning of its own: take it from the list.
