//// The tool `view_image`: reads an image file out of the sandbox and hands it to
//// the hub. The sandbox answers a command only with a text of limited size, so
//// the file comes as base64 in parts. It may change meanwhile: its digest is
//// taken before the first part and must be the digest of the whole.
////
//// The idea is from FreeHand (github.com/microsoft/FreeHand): freeze the image once, name it by
//// its digest and give the bytes only to the model.

import agent_loop/ports.{type ToolCall}
import agent_loop/sandbox_tools/commands
import agent_loop/sandbox_tools/domain
import agent_loop/sandbox_tools/handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/text
import agent_loop/tools.{type ToolReport, Errored, Showed}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/result
import gleam/string

/// The hub has the same limit.
pub const byte_limit = 2_000_000

/// Bytes of one part. Its base64 stays under the 200 000 bytes of output that a
/// sandbox returns.
pub const part_bytes = 147_000

/// Characters of the name of an image that the model sees, here and beside the
/// image.
const label_characters = 12

const too_large = 84

/// Prints the size, and the digest of a file that is not too large.
const measure =
  "[ -f \"$1\" ] || exit 80
size=\"$(wc -c < \"$1\")\" || exit 1
echo \"$size\"
[ \"$size\" -le \"$2\" ] || exit 84
sha256sum < \"$1\""

/// `tail` may complain that `head` has enough, and that would end up in the
/// base64. A part that is too short is found by its length.
const part =
  "[ -f \"$1\" ] || exit 80
tail -c \"+$2\" < \"$1\" 2>/dev/null | head -c \"$3\" | base64 -w 0"

/// `keep` gives the bytes to the hub, which decides whether they are an image,
/// and returns its type and its name. An error is what to tell the model behind
/// the path.
pub fn run(
  sandbox: sandbox.Sandbox,
  keep: fn(BitArray) -> Result(#(String, String), String),
  call: ToolCall,
) -> ToolReport {
  let shown = {
    use path <- result.try(domain.parse_path(call))
    use content <- result.try(read(sandbox, path))
    use #(media_type, name) <- result.map(
      keep(content) |> result.map_error(fn(problem) { path <> problem }),
    )
    #(
      name,
      path
        <> ": "
        <> media_type
        <> ", "
        <> int.to_string(bit_array.byte_size(content))
        <> " bytes, image "
        <> string.slice(name, 0, label_characters),
    )
  }
  case shown {
    Ok(#(image, content)) ->
      Showed(call.id, text.both_ends(content, handler.report_limit), image)
    Error(message) ->
      Errored(call.id, text.both_ends(message, handler.report_limit))
  }
}

fn read(sandbox: sandbox.Sandbox, path: String) -> Result(BitArray, String) {
  use printed <- result.try(
    ask(sandbox, path, measure, [int.to_string(byte_limit)]),
  )
  let measured = {
    use #(size, digest) <- result.try(string.split_once(printed, "\n"))
    use size <- result.map(int.parse(string.trim(size)))
    #(size, string.slice(digest, 0, 64))
  }
  use #(size, digest) <- result.try(
    measured |> result.replace_error("no size of " <> path <> ": " <> printed),
  )
  use <- bool.guard(size == 0, Error(path <> " is empty"))
  use content <- result.try(parts(sandbox, path, size, <<>>))
  let actual =
    crypto.hash(crypto.Sha256, content)
    |> bit_array.base16_encode
    |> string.lowercase
  case actual == digest {
    True -> Ok(content)
    False -> Error(changed(path))
  }
}

fn parts(
  sandbox: sandbox.Sandbox,
  path: String,
  size: Int,
  read: BitArray,
) -> Result(BitArray, String) {
  let offset = bit_array.byte_size(read)
  use <- bool.guard(offset >= size, Ok(read))
  let wanted = int.min(part_bytes, size - offset)
  use printed <- result.try(
    ask(sandbox, path, part, [int.to_string(offset + 1), int.to_string(wanted)]),
  )
  case bit_array.base64_decode(string.trim(printed)) {
    Ok(bytes) ->
      // A shorter part means a shorter file. It also must not repeat for ever.
      case bit_array.byte_size(bytes) == wanted {
        True -> parts(sandbox, path, size, <<read:bits, bytes:bits>>)
        False -> Error(changed(path))
      }
    Error(Nil) -> Error("a part of " <> path <> " came back damaged: try again")
  }
}

fn changed(path: String) -> String {
  path <> " changed while it was read: try again when nothing writes to it"
}

fn ask(
  sandbox: sandbox.Sandbox,
  path: String,
  script: String,
  arguments: List(String),
) -> Result(String, String) {
  let command =
    commands.with_arguments(script, [commands.file(path), ..arguments])
  use command <- result.try(handler.fitting(command))
  use output <- result.try(
    sandbox.run(command, commands.file_seconds)
    |> result.map_error(handler.failure),
  )
  case output.timed_out, output.exit_code {
    True, _ -> Error("reading " <> path <> " took too long")
    False, 0 -> Ok(output.text)
    False, code if code == commands.no_file ->
      Error(path <> " is missing or not a regular file")
    False, code if code == too_large ->
      Error(
        path
        <> " has "
        <> string.trim(output.text)
        <> " bytes, the limit is "
        <> int.to_string(byte_limit)
        <> ": make a smaller copy and look at that",
      )
    False, code ->
      Error(output.text <> "\n[exit code " <> int.to_string(code) <> "]")
  }
}
