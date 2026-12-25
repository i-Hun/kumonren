//// Whole files into the sandbox and out of it. A sandbox takes and gives texts
//// of limited size, so a file travels as base64 in parts.

import agent_loop/sandbox_tools/commands
import agent_loop/sandbox_tools/handler
import agent_loop/sandbox_tools/ports.{type Failure, type Output}
import gleam/bit_array
import gleam/bool
import gleam/crypto
import gleam/int
import gleam/result
import gleam/string

/// Runs the text of a command for at most so many seconds.
pub type Run =
  fn(String, Int) -> Result(Output, Failure)

/// Bytes of one part on the way out. Its base64 stays under the 200 000 bytes of
/// output that a sandbox returns.
pub const read_bytes = 147_000

/// Bytes of one part on the way in. Its base64 leaves room for a long path in
/// the longest command that a sandbox takes.
pub const write_bytes = 60_000

/// Prints the size, and the digest unless the file is too large.
const measure =
  "[ -f \"$1\" ] || exit 80
size=\"$(wc -c < \"$1\")\" || exit 1
echo \"$size\"
[ \"$size\" -le \"$2\" ] || exit 0
sha256sum < \"$1\""

/// `tail` may complain that `head` has enough, and that would end up in the
/// base64. A part that is too short is found by its length.
const part =
  "[ -f \"$1\" ] || exit 80
tail -c \"+$2\" < \"$1\" 2>/dev/null | head -c \"$3\" | base64 -w 0"

/// Puts a part at its place in a file on the side, so that a part that comes
/// twice or late does not spoil that file. It stays in `/tmp` when the last part
/// never comes, for the next try with the same content.
const put =
  "[ ! -e \"$1\" ] || [ -f \"$1\" ] || exit 80
printf %s \"$4\" | base64 -d | dd of=\"$2\" oflag=seek_bytes seek=\"$3\" conv=notrunc status=none"

/// Behind the last part. The file itself is touched only when the whole content
/// is there. It keeps its mode and its links.
const finish =
  " || exit 1
trap 'rm -f \"$2\"' EXIT
[ \"$(sha256sum < \"$2\")\" = \"$5  -\" ] ||
  { echo 'parts of the content are missing: look at the file and write it again'; exit 1; }
case \"$1\" in */*)
  directory=\"${1%/*}\"
  [ -z \"$directory\" ] || mkdir -p -- \"$directory\" || exit 1
esac
cat \"$2\" > \"$1\""

/// Why a file was not read or not written as asked.
pub type FileProblem {
  NotSent(handler.CommandTooLong)
  /// The sandbox gave no output. After `Unavailable` a command may still run.
  NoOutput(Failure)
  TookTooLong(path: String)
  NoFile(path: String)
  TooLarge(path: String, bytes: Int, limit: Int)
  CommandFailed(printed: String, exit_code: Int)
  NoSize(path: String, printed: String)
  ChangedMeanwhile(path: String)
  DamagedPart(path: String)
  /// The content to write ends inside a byte.
  NotWholeBytes(path: String)
  /// The content to write has no bytes where its next part should be.
  NoSuchPart(path: String)
}

/// What to tell the model.
pub fn problem_to_string(problem: FileProblem) -> String {
  case problem {
    NotSent(too_long) -> handler.too_long_to_string(too_long)
    NoOutput(failure) -> handler.failure_to_string(failure)
    TookTooLong(path:) -> path <> " took too long"
    NoFile(path:) -> path <> " is missing or not a regular file"
    TooLarge(path:, bytes:, limit:) ->
      path
      <> " has "
      <> int.to_string(bytes)
      <> " bytes, the limit is "
      <> int.to_string(limit)
      <> ": make a smaller one"
    CommandFailed(printed:, exit_code:) ->
      printed <> "\n[exit code " <> int.to_string(exit_code) <> "]"
    NoSize(path:, printed:) -> "no size of " <> path <> ": " <> printed
    ChangedMeanwhile(path:) ->
      path <> " changed while it was read: try again when nothing writes to it"
    DamagedPart(path:) ->
      "a part of " <> path <> " came back damaged: try again"
    NotWholeBytes(path:) -> "the content for " <> path <> " is not whole bytes"
    NoSuchPart(path:) -> "no such part of the content for " <> path
  }
}

/// The bytes of a file of up to `limit` bytes. The
/// file may change meanwhile: its digest is taken before the first part and must
/// be the digest of the whole.
pub fn read(
  run: Run,
  path: String,
  limit: Int,
) -> Result(BitArray, FileProblem) {
  use printed <- result.try(ask(run, path, measure, [int.to_string(limit)]))
  let measured = {
    use #(size, digest) <- result.try(string.split_once(printed, "\n"))
    use size <- result.map(int.parse(string.trim(size)))
    #(size, string.slice(digest, 0, 64))
  }
  use #(size, digest) <- result.try(
    measured |> result.replace_error(NoSize(path:, printed:)),
  )
  use <- bool.guard(size == 0, Ok(<<>>))
  use <- bool.guard(size > limit, Error(TooLarge(path:, bytes: size, limit:)))
  use content <- result.try(parts(run, path, size, <<>>))
  case digest_of(content) == digest {
    True -> Ok(content)
    False -> Error(ChangedMeanwhile(path:))
  }
}

fn parts(
  run: Run,
  path: String,
  size: Int,
  read: BitArray,
) -> Result(BitArray, FileProblem) {
  let offset = bit_array.byte_size(read)
  use <- bool.guard(offset >= size, Ok(read))
  let wanted = int.min(read_bytes, size - offset)
  use printed <- result.try(
    ask(run, path, part, [int.to_string(offset + 1), int.to_string(wanted)]),
  )
  case bit_array.base64_decode(string.trim(printed)) {
    Ok(bytes) ->
      // A shorter part means a shorter file. It also must not repeat for ever.
      case bit_array.byte_size(bytes) == wanted {
        True -> parts(run, path, size, <<read:bits, bytes:bits>>)
        False -> Error(ChangedMeanwhile(path:))
      }
    Error(Nil) -> Error(DamagedPart(path:))
  }
}

fn digest_of(content: BitArray) -> String {
  crypto.hash(crypto.Sha256, content)
  |> bit_array.base16_encode
  |> string.lowercase
}

/// Replaces a file and makes the directories to it. The old file stays until all parts of the new content are there.
pub fn write(
  run: Run,
  path: String,
  content: BitArray,
) -> Result(Nil, FileProblem) {
  let size = bit_array.byte_size(content)
  use content <- result.try(
    bit_array.slice(content, 0, size)
    |> result.replace_error(NotWholeBytes(path:)),
  )
  let digest = digest_of(content)
  let side = "/tmp/kumonren-" <> digest_of(<<path:utf8, 0, digest:utf8>>)
  write_from(run, path, side, content, digest, 0)
}

fn write_from(
  run: Run,
  path: String,
  side: String,
  content: BitArray,
  digest: String,
  offset: Int,
) -> Result(Nil, FileProblem) {
  let left = bit_array.byte_size(content) - offset
  let size = int.min(write_bytes, left)
  use bytes <- result.try(
    bit_array.slice(content, offset, size)
    |> result.replace_error(NoSuchPart(path:)),
  )
  let arguments = [
    side,
    int.to_string(offset),
    bit_array.base64_encode(bytes, True),
    digest,
  ]
  case size == left {
    True -> ask(run, path, put <> finish, arguments) |> result.replace(Nil)
    False -> {
      use _ <- result.try(ask(run, path, put, arguments))
      write_from(run, path, side, content, digest, offset + size)
    }
  }
}

fn ask(
  run: Run,
  path: String,
  script: String,
  arguments: List(String),
) -> Result(String, FileProblem) {
  let command =
    commands.with_arguments(script, [commands.file(path), ..arguments])
  use command <- result.try(
    handler.fitting(command) |> result.map_error(NotSent),
  )
  use output <- result.try(
    run(command, commands.file_seconds) |> result.map_error(NoOutput),
  )
  case output.ending, output.exit_code {
    ports.TimedOut, _ -> Error(TookTooLong(path:))
    ports.Exited, 0 -> Ok(output.text)
    ports.Exited, code if code == commands.no_file -> Error(NoFile(path:))
    ports.Exited, code ->
      Error(CommandFailed(printed: output.text, exit_code: code))
  }
}
