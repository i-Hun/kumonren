//// How a sandbox gets the text of a command, and how its programs learn the way
//// out. Through standard input where arguments are limited in length or land in
//// an audit log, as on Kubernetes; Docker takes the text as an argument.

import gleam/int
import gleam/string
import sandbox/domain.{type Command}

/// The script in the image of the sandbox.
pub const path = "/usr/local/bin/run-command.sh"

/// The environment of every command: the only way out. A program that ignores it
/// reaches nothing.
pub fn proxy_variables(proxy: String) -> List(String) {
  let way = "=http://" <> proxy
  // A server that the agent runs itself is not behind the proxy.
  let own = "=localhost,127.0.0.1,::1"
  [
    "HTTPS_PROXY" <> way,
    "https_proxy" <> way,
    "HTTP_PROXY" <> way,
    "http_proxy" <> way,
    "NO_PROXY" <> own,
    "no_proxy" <> own,
    "NODE_USE_ENV_PROXY=1",
  ]
}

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
  let length = string.code_unit_size(domain.text(command))
  ["bash", "-c", wrapper, "run", ..call(command, script, int.to_string(length))]
}

/// Runs the script in the image with the text as its last argument. The text is
/// shorter than the longest argument of Linux.
pub fn direct(command: Command) -> List(String) {
  call(command, path, domain.text(command))
}

fn call(command: Command, script: String, last: String) -> List(String) {
  let seconds = int.to_string(domain.seconds(command))
  [script, seconds, int.to_string(domain.output_limit), last]
}
