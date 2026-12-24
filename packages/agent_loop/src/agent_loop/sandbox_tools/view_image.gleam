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
/// and returns its type and its name. `refusal_to_string` gives what to tell the
/// model behind the path when it refused them.
pub fn run(
  sandbox: sandbox.Sandbox,
  keep: fn(BitArray) -> Result(#(String, String), refusal),
  refusal_to_string: fn(refusal) -> String,
  call: ToolCall,
) -> ToolReport {
  let shown = {
    use path <- result.try(
      domain.parse_path(call) |> result.map_error(InvalidCall),
    )
    use content <- result.try(read(sandbox, path))
    use #(media_type, name) <- result.map(
      keep(content)
      |> result.map_error(fn(refusal) {
        NotKept(path:, reason: refusal_to_string(refusal))
      }),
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
    Error(problem) -> {
      let message = problem_to_string(problem)
      Errored(call.id, text.both_ends(message, handler.report_limit))
    }
  }
}

/// Why no image is shown.
type Problem {
  InvalidCall(domain.InvalidCall)
  NotSent(handler.CommandTooLong)
  /// The sandbox gave no output.
  NoOutput(sandbox.Failure)
  TookTooLong(path: String)
  NoFile(path: String)
  /// `size` is what the sandbox printed.
  TooLarge(path: String, size: String)
  CommandFailed(printed: String, exit_code: Int)
  NoSize(path: String, printed: String)
  EmptyFile(path: String)
  ChangedMeanwhile(path: String)
  DamagedPart(path: String)
  /// The hub refused the bytes.
  NotKept(path: String, reason: String)
}

/// What to tell the model.
fn problem_to_string(problem: Problem) -> String {
  case problem {
    InvalidCall(invalid) -> domain.invalid_call_to_string(invalid)
    NotSent(too_long) -> handler.too_long_to_string(too_long)
    NoOutput(failure) -> handler.failure_to_string(failure)
    TookTooLong(path:) -> "reading " <> path <> " took too long"
    NoFile(path:) -> path <> " is missing or not a regular file"
    TooLarge(path:, size:) ->
      path
      <> " has "
      <> size
      <> " bytes, the limit is "
      <> int.to_string(byte_limit)
      <> ": make a smaller copy and look at that"
    CommandFailed(printed:, exit_code:) ->
      printed <> "\n[exit code " <> int.to_string(exit_code) <> "]"
    NoSize(path:, printed:) -> "no size of " <> path <> ": " <> printed
    EmptyFile(path:) -> path <> " is empty"
    ChangedMeanwhile(path:) ->
      path <> " changed while it was read: try again when nothing writes to it"
    DamagedPart(path:) ->
      "a part of " <> path <> " came back damaged: try again"
    NotKept(path:, reason:) -> path <> reason
  }
}

fn read(sandbox: sandbox.Sandbox, path: String) -> Result(BitArray, Problem) {
  use printed <- result.try(
    ask(sandbox, path, measure, [int.to_string(byte_limit)]),
  )
  let measured = {
    use #(size, digest) <- result.try(string.split_once(printed, "\n"))
    use size <- result.map(int.parse(string.trim(size)))
    #(size, string.slice(digest, 0, 64))
  }
  use #(size, digest) <- result.try(
    measured |> result.replace_error(NoSize(path:, printed:)),
  )
  use <- bool.guard(size == 0, Error(EmptyFile(path:)))
  use content <- result.try(parts(sandbox, path, size, <<>>))
  let actual =
    crypto.hash(crypto.Sha256, content)
    |> bit_array.base16_encode
    |> string.lowercase
  case actual == digest {
    True -> Ok(content)
    False -> Error(ChangedMeanwhile(path:))
  }
}

fn parts(
  sandbox: sandbox.Sandbox,
  path: String,
  size: Int,
  read: BitArray,
) -> Result(BitArray, Problem) {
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
        False -> Error(ChangedMeanwhile(path:))
      }
    Error(Nil) -> Error(DamagedPart(path:))
  }
}

fn ask(
  sandbox: sandbox.Sandbox,
  path: String,
  script: String,
  arguments: List(String),
) -> Result(String, Problem) {
  let command =
    commands.with_arguments(script, [commands.file(path), ..arguments])
  use command <- result.try(
    handler.fitting(command) |> result.map_error(NotSent),
  )
  use output <- result.try(
    sandbox.run(command, commands.file_seconds)
    |> result.map_error(NoOutput),
  )
  case output.ending, output.exit_code {
    sandbox.TimedOut, _ -> Error(TookTooLong(path:))
    sandbox.Exited, 0 -> Ok(output.text)
    sandbox.Exited, code if code == commands.no_file -> Error(NoFile(path:))
    sandbox.Exited, code if code == too_large ->
      Error(TooLarge(path:, size: string.trim(output.text)))
    sandbox.Exited, code ->
      Error(CommandFailed(printed: output.text, exit_code: code))
  }
}
