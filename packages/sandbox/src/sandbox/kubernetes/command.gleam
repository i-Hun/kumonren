//// The way of a command into the pod and of its output back, as version 4 of
//// the exec protocol of Kubernetes has it. The first byte of a frame is its
//// channel. Pure.

import gleam/bit_array
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/string
import gleam/uri
import sandbox/domain.{type Command}
import sandbox/kubernetes/manifest

/// The name to ask for when the connection becomes a WebSocket.
pub const protocol = "v4.channel.k8s.io"

/// Takes the text of the command from standard input. Kubernetes writes a URL
/// to its audit log and limits its length, so the text must not be in one.
/// This version of the protocol cannot end standard input, hence the length.
/// The `x` saves newlines at the end, which `$()` drops. If the connection
/// breaks, a part of the text may mean something else, so it does not run.
const wrapper =
  "size() { local LC_ALL=C; echo \"${#1}\"; }
text=\"$(head -c \"$4\"; echo x)\"
text=\"${text%x}\"
[ \"$(size \"$text\")\" = \"$4\" ] || exit 1
exec \"$1\" \"$2\" \"$3\" \"$text\""

/// What a pod runs for one command. `script` is the path of `run-command.sh`.
/// The programs of the command learn the only way out from the environment. A
/// program that ignores it reaches nothing.
pub fn arguments(
  command: Command,
  proxy proxy: String,
  script script: String,
) -> List(String) {
  let way = "=http://" <> proxy
  // A server that the agent runs itself is not behind the proxy.
  let own = "=localhost,127.0.0.1,::1"
  [
    "env",
    "HTTPS_PROXY" <> way,
    "https_proxy" <> way,
    "HTTP_PROXY" <> way,
    "http_proxy" <> way,
    "NO_PROXY" <> own,
    "no_proxy" <> own,
    "NODE_USE_ENV_PROXY=1",
    ..start(command, script)
  ]
}

fn start(command: Command, script: String) -> List(String) {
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

/// The query of the exec request.
pub fn query(command: Command, proxy proxy: String) -> String {
  let arguments =
    arguments(command, proxy:, script: "/usr/local/bin/run-command.sh")
  [
    #("container", manifest.container),
    #("stdin", "true"),
    #("stdout", "true"),
    #("stderr", "true"),
    ..list.map(arguments, fn(argument) { #("command", argument) })
  ]
  |> uri.query_to_string
}

/// The one frame that we send.
pub fn input(command: Command) -> BitArray {
  <<0, domain.text(command):utf8>>
}

/// What is known after a frame.
pub type Progress {
  More(printed: BitArray)
  /// The command ended, and this is all of its standard output.
  Finished(printed: BitArray)
  /// Nobody can say what the command did.
  Lost
}

/// Adds one frame to what was printed before it, up to `limit` bytes. The
/// script never prints more, but a program in the sandbox may write past it.
pub fn read(printed: BitArray, frame: BitArray, limit limit: Int) -> Progress {
  case frame {
    <<1, output:bits>> -> {
      let size = bit_array.byte_size(printed) + bit_array.byte_size(output)
      case size > limit {
        True -> Lost
        False -> More(bit_array.append(printed, output))
      }
    }
    // Every channel opens with an empty frame.
    <<3>> -> More(printed)
    <<3, status:bits>> -> {
      let decoder = decode.at(["status"], decode.string)
      case json.parse_bits(status, decoder) {
        Ok("Success") -> Finished(printed)
        _ -> Lost
      }
    }
    _ -> More(printed)
  }
}
