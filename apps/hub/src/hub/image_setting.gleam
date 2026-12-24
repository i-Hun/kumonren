//// The one setting about images: the most tokens that the model takes for one.
//// It says whether the model sees images at all, and what one costs at most.

import gleam/int
import gleam/result
import models

/// One image may take the same share of the input as one tool result: a larger
/// one could end a turn that did nothing wrong.
const input_share = 4

/// Without a value, or with 0, the model sees no images.
pub fn read(
  value: Result(String, Nil),
  route: models.Route,
  input_tokens: Int,
) -> Result(models.Route, Nil) {
  case value {
    Error(Nil) | Ok("") -> Ok(route)
    Ok(text) ->
      case int.parse(text) {
        Ok(0) -> Ok(route)
        Ok(tokens) if tokens > 0 && tokens <= input_tokens / input_share ->
          models.seeing(route, tokens) |> result.replace_error(Nil)
        _ -> Error(Nil)
      }
  }
}
