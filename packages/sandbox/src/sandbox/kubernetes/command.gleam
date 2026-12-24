//// The way of a command into the pod and of its output back, as version 4 of
//// the exec protocol of Kubernetes has it. The first byte of a frame is its
//// channel. Pure.

import gleam/bit_array
import gleam/dynamic/decode
import gleam/json
import gleam/list
import gleam/uri
import sandbox/domain.{type Command}
import sandbox/kubernetes/manifest
import sandbox/script

/// The name to ask for when the connection becomes a WebSocket.
pub const protocol = "v4.channel.k8s.io"

/// What a pod runs for one command. `script` is the path of `run-command.sh`.
/// The programs of the command learn the only way out from the environment. A
/// program that ignores it reaches nothing.
pub fn arguments(
  command: Command,
  proxy proxy: String,
  script path: String,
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
    ..script.arguments(command, script: path)
  ]
}

/// The query of the exec request.
pub fn query(command: Command, proxy proxy: String) -> String {
  let arguments = arguments(command, proxy:, script: script.path)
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
