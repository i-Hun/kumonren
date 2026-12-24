//// The one setting about images: the most tokens that the model takes for one.
//// It says whether the model sees images at all, and what one costs at most.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import models

/// One image may take the same share of the input as one tool result: a larger
/// one could end a turn that did nothing wrong.
const input_share = 4

/// Why the setting is refused.
pub type SettingError {
  NotATokenCount(value: String)
  /// The image would take too much of the input.
  OverShare(tokens: Int, maximum: Int)
  RouteRefused(models.Invalid)
}

/// Without a value, or with 0, the model sees no images.
pub fn read(
  value: Option(String),
  route: models.Route,
  input_tokens: Int,
) -> Result(models.Route, SettingError) {
  let maximum = input_tokens / input_share
  case value {
    None | Some("") -> Ok(route)
    Some(text) ->
      case int.parse(text) {
        Ok(0) -> Ok(route)
        Ok(tokens) if tokens > maximum -> Error(OverShare(tokens:, maximum:))
        Ok(tokens) if tokens > 0 ->
          models.seeing(route, tokens) |> result.map_error(RouteRefused)
        Ok(_) | Error(Nil) -> Error(NotATokenCount(text))
      }
  }
}
