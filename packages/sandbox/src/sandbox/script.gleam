//// How a sandbox gets the text of a command: through standard input. OpenShell
//// takes no argument over 32 KiB, and Kubernetes writes arguments to its audit
//// log and limits their length.

import gleam/int
import gleam/string
import sandbox/domain.{type Command}

/// The script in the image of the sandbox.
pub const path = "/usr/local/bin/run-command.sh"

/// A driver may not be able to end standard input, hence the length.
/// The `x` saves newlines at the end, which `$()` drops. If the connection
/// breaks, a part of the text may mean something else, so it does not run.
const wrapper =
  "size() { local LC_ALL=C; echo \"${#1}\"; }
text=\"$(head -c \"$4\"; echo x)\"
text=\"${text%x}\"
[ \"$(size \"$text\")\" = \"$4\" ] || exit 1
exec \"$1\" \"$2\" \"$3\" \"$text\""

/// Runs `script` with the text that comes on standard input.
pub fn arguments(command: Command, script script: String) -> List(String) {
  [
    "bash",
    "-c",
    wrapper,
    "run",
    script,
    int.to_string(domain.seconds(command)),
    int.to_string(domain.output_limit),
    int.to_string(string.code_unit_size(domain.text(command))),
  ]
}
