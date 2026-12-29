//// One private Git checkout for a running task on the person's disk. The hub
//// chooses the board; the sandbox sees only a digest and a commit, never an id.

import agent_loop.{
  type SandboxFailure, type SandboxOutput, type ToolCall, type ToolReport,
}
import change_github
import engine/hub_client.{type Send, type Turn}
import engine/tools
import gleam/bit_array
import gleam/bool
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string

pub const name = "task_checkout"

const description =
  "Prepare or resume a running personal task's own checkout of the local Git repository project. Use the same pinned commit on retries. For every task edit use the returned relative path; cd there in each shell call. Never edit project for the task."

fn allowed(turn: Turn) -> Bool {
  case turn.sandbox {
    None -> False
    Some(disk) ->
      disk.home == hub_client.Kept && turn.agent == None && turn.reports == []
  }
}

pub fn offered(turn: Turn) -> List(agent_loop.TurnTool) {
  use <- bool.guard(!allowed(turn), [])
  let parameters =
    tools.object(
      [
        #("task", tools.field("string", "The running task id from tasks list.")),
        #(
          "commit",
          tools.field(
            "string",
            "Full commit SHA in project: 40 lowercase hexadecimal digits.",
          ),
        ),
      ],
      ["task", "commit"],
    )
  [agent_loop.exclusive_tool(name, description, parameters)]
}

type Run =
  fn(String, Int) -> Result(SandboxOutput, SandboxFailure)

pub fn run_or(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
  otherwise: fn() -> ToolReport,
) -> ToolReport {
  case call.name == name {
    False -> otherwise()
    True -> checkout(send, turn, run, call) |> tools.reported(call, message)
  }
}

type Problem {
  NotPersonal
  InvalidRequest
  Refused(tools.Problem)
  NotRunning
  OtherModel
  NoOutput(SandboxFailure)
  TimedOut
  UnsafeCheckout
  UnavailableCommit
  Failed
}

fn message(problem: Problem) -> String {
  case problem {
    NotPersonal -> "error: a personal persistent sandbox is required"
    InvalidRequest -> "error: give a task id and a full lowercase commit SHA"
    Refused(problem) -> tools.problem_to_string(problem)
    NotRunning -> "error: no such running task on your board"
    OtherModel -> "error: use a chat with the task's model for this checkout"
    // The loop and restart accounting recognize this exact journal text.
    NoOutput(failure) if failure == agent_loop.sandbox_unavailable ->
      "no answer from the sandbox: the call may have run, check before you repeat it"
    NoOutput(_) -> "error: the sandbox did not run the checkout"
    TimedOut -> "error: checkout timed out; retry with the same task and commit"
    UnsafeCheckout ->
      "error: unsafe checkout or different task or base; inspect it without resetting"
    UnavailableCommit -> "error: project must contain the exact local commit"
    Failed -> "error: could not prepare the local task checkout"
  }
}

fn checkout(
  send: Send,
  turn: Turn,
  run: Run,
  call: ToolCall,
) -> Result(String, Problem) {
  use <- bool.guard(!allowed(turn), Error(NotPersonal))
  let fields = decode.dict(decode.string, decode.string)
  use fields <- result.try(
    tools.arguments(call, fields) |> result.map_error(Refused),
  )
  use #(task, commit) <- result.try(
    case
      dict.size(fields),
      dict.get(fields, "task"),
      dict.get(fields, "commit")
    {
      2, Ok(task), Ok(commit) if task != "" -> Ok(#(task, commit))
      _, _, _ -> Error(InvalidRequest)
    },
  )
  use <- bool.guard(
    string.code_unit_size(commit) != 40
      || commit != string.lowercase(commit)
      || result.is_error(bit_array.base16_decode(commit)),
    Error(InvalidRequest),
  )
  let item = {
    use id <- decode.field("id", decode.string)
    use status <- decode.field("status", decode.string)
    use model <- decode.field("model", decode.optional(decode.string))
    decode.success(#(id, status, model))
  }
  use running <- result.try(
    hub_client.post(
      send,
      turn,
      "tasks",
      "checkout-" <> tools.digest(call.id),
      [#("action", json.string("checkout")), #("task", json.string(task))],
      decode.at(["task"], item),
    )
    |> result.map_error(fn(error) { Refused(tools.HubRefused(error)) }),
  )
  use <- bool.guard(
    running.0 != task || running.1 != "running",
    Error(NotRunning),
  )
  use <- bool.guard(running.2 != Some(turn.model), Error(OtherModel))
  let key = change_github.task_key(task)
  let root = ".kumonren/tasks/" <> key
  let path = root <> "/work"
  use output <- result.try(
    run(command(key, root, commit), 120) |> result.map_error(NoOutput),
  )
  use <- bool.guard(output.ending != agent_loop.exited, Error(TimedOut))
  case output.exit_code {
    0 ->
      Ok(
        "path: "
        <> path
        <> "\npinned commit: "
        <> commit
        <> "\nUse this path for every task edit. In each shell call: cd "
        <> path
        <> " && ...",
      )
    41 -> Error(UnsafeCheckout)
    42 -> Error(UnavailableCommit)
    _ -> Error(Failed)
  }
}

/// One filesystem transaction under a lock on the task directory. All arguments
/// are engine paths or verified hex. No user config, templates or Git environment.
fn command(key: String, root: String, commit: String) -> String {
  "/usr/bin/env -i PATH=/usr/bin:/bin HOME=/dev/null LC_ALL=C GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file GIT_TERMINAL_PROMPT=0 GIT_NO_REPLACE_OBJECTS=1 GIT_NO_LAZY_FETCH=1 GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0=/dev/null /bin/bash -euo pipefail -s -- "
  <> key
  <> " "
  <> root
  <> " "
  <> commit
  <> " <<'CHECKOUT'\n"
  <> filesystem
  <> prepare
  <> "CHECKOUT\n"
}

const filesystem = "umask 077
root=$2 base=$3
work=$root/work stage=$root/staging
owner=kumonren:$1:$base
branch=" <> change_github.branch_prefix <> "$1
for dir in .kumonren .kumonren/tasks $root; do
  [[ ! -L $dir ]] || exit 41
  mkdir -p -- $dir
  [[ -d $dir && -O $dir ]] || exit 41
done
exec 9<$root
flock -x 9

# Do not follow redirects even for a read. No shared inodes or special files.
private_tree() {
  local bad
  bad=$(find \"$1\" \\( ! -uid \"$EUID\" -o ! -type d ! \\( -type f -links 1 \\) \\) -printf x -quit)
  [[ -z $bad ]] || exit 41
}
owned() {
  [[ -f $1 && ! -L $1 && -O $1 ]] || exit 41
  printf '%s\\n' $owner | cmp -s - \"$1\" || exit 41
}
standalone() {
  local gitdir=$1/.git entry
  [[ -d $1 && ! -L $1 && -O $1 && -d $gitdir && ! -L $gitdir ]] || exit 41
  for entry in commondir gitdir worktrees config.worktree objects/info/alternates objects/info/http-alternates info/grafts refs/replace; do
    [[ ! -e $gitdir/$entry && ! -L $gitdir/$entry ]] || exit 41
  done
}
validate() {
  local tree=$1 keys key
  private_tree $tree
  standalone $tree
  owned $tree/.git/kumonren-task
  [[ -f $tree/.git/index && -f $tree/.git/HEAD ]] || exit 41
  keys=$(git config --file $tree/.git/config --no-includes --name-only --list)
  while read -r key; do
    case $key in
      core.repositoryformatversion|core.filemode|core.bare|core.logallrefupdates|core.hookspath|user.name|user.email) ;;
      *) exit 41 ;;
    esac
  done <<< \"$keys\"
  [[ $(git -C $tree config --local core.hooksPath) == /dev/null ]] || exit 41
  [[ $(git -C $tree rev-parse --show-toplevel) == \"$PWD/$tree\" ]] || exit 41
  [[ $(git -C $tree symbolic-ref HEAD) == refs/heads/$branch ]] || exit 41
  git -C $tree merge-base --is-ancestor $base HEAD || exit 41
}
"

/// A published tree is only inspected. The separate staging marker survives a
/// killed Git process, so the next holder can remove its partial tree safely.
const prepare =
  "if [[ -e $work || -L $work ]]; then
  validate $work
  exit 0
fi
standalone project
private_tree project/.git
[[ $(git --git-dir=project/.git cat-file -t $base) == commit ]] || exit 42
if [[ -e $stage || -L $stage ]]; then
  [[ -d $stage && ! -L $stage && -O $stage ]] || exit 41
  owned $stage/owner
  [[ ! -L $stage/tree ]] || exit 41
  rm -rf --one-file-system -- $stage/tree
else
  # A crash before the marker is complete must not reserve the staging name.
  pending=$(mktemp -d $root/.staging.XXXXXXXX)
  printf '%s\\n' $owner > $pending/owner
  mv -Tn -- $pending $stage
  [[ ! -e $pending ]] || exit 41
fi
tree=$stage/tree
git init -q --template= $tree
git -C $tree config core.hooksPath /dev/null
git -C $tree fetch -q --no-tags --no-write-fetch-head --no-recurse-submodules \"$PWD/project/.git\" $base || exit 42
[[ $(git -C $tree cat-file -t $base) == commit ]] || exit 42
git -C $tree checkout -qb $branch $base
[[ $(git -C $tree rev-parse HEAD) == $base ]] || exit 42
printf '%s\\n' $owner > $tree/.git/kumonren-task
validate $tree
mv -Tn -- $tree $work
[[ ! -e $tree ]] || exit 41
rm -- $stage/owner
rmdir $stage
"
