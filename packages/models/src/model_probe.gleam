//// One short answer of a model, to see that the settings of its provider work
//// and that the model can use a tool, without which no agent works. Nothing is
//// reserved, saved or counted.

import gleam/dict
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/option.{None}
import gleam/result
import models/domain
import models/input
import models/ports.{type Provider}

/// Why the model gave no answer. No detail holds the key.
pub type Failure {
  Unreachable
  Unauthorized
  ModelNotFound
  TimedOut
  BadAnswer(detail: String)
}

const question =
  "{\"messages\":[{\"role\":\"user\",\"content\":\"Call the tool ready now. Write nothing else.\"}],\"tools\":[{\"type\":\"function\",\"function\":{\"name\":\"ready\",\"description\":\"Says that you are ready.\",\"parameters\":{\"type\":\"object\",\"properties\":{}}}}]}"

/// Room for a model that thinks before it answers.
const answer_tokens = 1024

pub fn ask(
  provider: Provider,
  model: String,
  max_output_tokens max_output_tokens: Int,
) -> Result(Nil, Failure) {
  case input.parse(question) {
    Error(_) -> Error(BadAnswer("the question cannot be read"))
    Ok(checked) ->
      case
        provider.send(ports.Request(
          request_id: "probe",
          route: model,
          input: checked,
          images: dict.new(),
          max_output_tokens: int.min(max_output_tokens, answer_tokens),
          cache_hints: False,
          show: None,
        ))
      {
        // A turn does not take the answer of a model that it did not pay for.
        Ok(answer) if answer.model != model ->
          Error(BadAnswer("the answer names another model"))
        Ok(answer) -> said(answer.output)
        Error(ports.Interrupted(failure:)) -> Error(category(failure))
      }
  }
}

/// A call, or a reply that the output limit cut before one: the model is there.
fn said(output: String) -> Result(Nil, Failure) {
  let decoder = {
    use content <- decode.field("content", decode.string)
    use calls <- decode.field("tool_calls", decode.list(decode.dynamic))
    use cut <- decode.optional_field("cut", False, decode.bool)
    use declined <- decode.optional_field("declined", False, decode.bool)
    decode.success(case calls {
      _ if declined -> Error("the provider declined to answer")
      [_, ..] -> Ok(Nil)
      [] if cut -> Ok(Nil)
      [] if content == "" -> Error("the answer is empty")
      [] -> Error("the model answered but did not use the tool it was given")
    })
  }
  json.parse(output, decoder)
  |> result.unwrap(Error("the answer is empty"))
  |> result.map_error(BadAnswer)
}

fn category(failure: domain.Failure) -> Failure {
  case failure {
    domain.NotConnected -> Unreachable
    domain.ContextOverflow -> BadAnswer("the request was too large")
    domain.Refused(status:, ..) | domain.Unproven(status:, ..) ->
      case status {
        401 | 403 -> Unauthorized
        404 -> ModelNotFound
        _ -> BadAnswer("HTTP " <> int.to_string(status))
      }
    domain.Lost("timeout") -> TimedOut
    domain.Lost(_) -> Unreachable
    domain.Unusable(code) -> BadAnswer(code)
  }
}
