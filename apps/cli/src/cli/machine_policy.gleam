//// The policy file of this machine: the commands that may run without a
//// question. It only adds questions to what the hub asks.

import gleam/list
import gleam/string
import simplifile

/// Whoever owns the machine can keep this one out of reach of the account that
/// runs the commands. It takes the place of the policy of the account.
pub const shared = "/etc/kumonren/machine-policy"

/// What `machine install` writes where there is no policy yet.
pub const first =
  "# The commands that may run on this machine without a question.
# Every other command waits for `machine review`.
#
#   *             any command
#   git status    exactly this command
#   git log *     this command, alone or with plain arguments: no options such as
#                 --output=x, no quotes, no shell characters such as ; | & < > $ ` ( )
#   git diff --stat *   the same with an option that the line names
#
# The settings under Autonomy in the hub can still ask. Changes apply to the next
# command.
*
"

/// Whether the first of these files that exists wants a person to decide. With
/// none the hub decides alone. A file that cannot be read asks about everything.
pub fn asks(paths: List(String), command: String) -> Bool {
  case paths {
    [] -> False
    [path, ..rest] ->
      case simplifile.read(path) {
        Ok(text) -> !allows(text, command)
        Error(simplifile.Enoent) -> asks(rest, command)
        Error(_) -> True
      }
  }
}

pub fn allows(policy: String, command: String) -> Bool {
  string.split(policy, "\n")
  |> list.map(string.trim)
  |> list.any(fn(line) {
    line != "" && !string.starts_with(line, "#") && matches(line, command)
  })
}

fn matches(line: String, command: String) -> Bool {
  case line == "*", string.ends_with(line, " *") {
    True, _ -> True
    False, False -> command == line
    False, True -> {
      let start = string.drop_end(line, 2)
      command == start
      || {
        string.starts_with(command, start <> " ")
        && plain(string.drop_start(command, string.length(start)))
      }
    }
  }
}

/// Nothing that the shell could read as more than words of this command, and no
/// option: one can write files or start another program.
fn plain(arguments: String) -> Bool {
  let allowed =
    "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-./:,=@%+"
  list.all(string.to_graphemes(arguments), string.contains(allowed, _))
  && !string.contains(arguments, " -")
}
