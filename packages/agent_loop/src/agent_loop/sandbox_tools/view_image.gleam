//// The tool `view_image`: reads an image file out of the sandbox and hands it to
//// the hub.
////
//// The idea is from FreeHand (github.com/microsoft/FreeHand): freeze the image once, name it by
//// its digest and give the bytes only to the model.

import agent_loop/ports.{type ToolCall}
import agent_loop/sandbox_tools/domain
import agent_loop/sandbox_tools/files
import agent_loop/sandbox_tools/handler
import agent_loop/sandbox_tools/ports as sandbox
import agent_loop/sandbox_tools/text
import agent_loop/tools.{type ToolReport, Errored, Showed}
import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/result
import gleam/string

/// The hub has the same limit.
pub const byte_limit = 2_000_000

/// Characters of the name of an image that the model sees, here and beside the
/// image.
const label_characters = 12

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
    use content <- result.try(
      files.read(sandbox.run, path, byte_limit) |> result.map_error(NotRead),
    )
    use <- bool.guard(content == <<>>, Error(EmptyFile(path:)))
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
  NotRead(files.FileProblem)
  EmptyFile(path: String)
  /// The hub refused the bytes.
  NotKept(path: String, reason: String)
}

/// What to tell the model.
fn problem_to_string(problem: Problem) -> String {
  case problem {
    InvalidCall(invalid) -> domain.invalid_call_to_string(invalid)
    NotRead(problem) -> files.problem_to_string(problem)
    EmptyFile(path:) -> path <> " is empty"
    NotKept(path:, reason:) -> path <> reason
  }
}
