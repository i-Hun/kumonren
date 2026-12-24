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
/// and returns its type and its name. An error is what to tell the model behind
/// the path.
pub fn run(
  sandbox: sandbox.Sandbox,
  keep: fn(BitArray) -> Result(#(String, String), String),
  call: ToolCall,
) -> ToolReport {
  let shown = {
    use path <- result.try(domain.parse_path(call))
    use content <- result.try(files.read(sandbox.run, path, byte_limit))
    use <- bool.guard(content == <<>>, Error(path <> " is empty"))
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
