//// Several paid attempts can compete for one assistant write. Only the loop
//// can compare their raw answers to that write: it normalizes call ids and
//// can replace unusable replies.

import agent_loop
import gleam/dynamic/decode
import gleam/json
import hub/replay/divergence.{type Divergence, Divergence}
import hub/replay/run.{type Step, Ask}

pub type Answers {
  Answers(key: String, model: String, output: String, earlier: List(String))
}

/// Fold sends in journal order, newest first in each group. Do not merge
/// across another request or a change of the expected model.
pub fn paid(
  replies: List(Answers),
  key: String,
  model: String,
  output: String,
) -> List(Answers) {
  case replies {
    [last, ..rest] if last.key == key && last.model == model -> [
      Answers(key, model, output, [last.output, ..last.earlier]),
      ..rest
    ]
    _ -> [Answers(key, model, output, []), ..replies]
  }
}

/// Only races need a prefix replay. The selected answer must still pass the
/// ordinary full replay, including the final result or durable stop.
pub fn ask(
  answers: Answers,
  number: Int,
  maximum: Int,
  finish: agent_loop.Finish,
  step: Int,
  matches: fn(Step) -> Bool,
) -> Result(Step, Divergence) {
  let current = case json.parse(answers.output, decoder(finish)) {
    Ok(reply) -> Ok(Ask(number, maximum, reply))
    Error(_) -> Error(Divergence(step, divergence.AnswerNotDecoded))
  }
  case answers.earlier {
    [] -> current
    [output, ..earlier] -> {
      let accepted = case current {
        Ok(candidate) -> matches(candidate)
        Error(_) -> False
      }
      case accepted {
        True -> current
        False -> {
          let next = Answers(..answers, output:, earlier:)
          ask(next, number, maximum, finish, step, matches)
        }
      }
    }
  }
}

fn decoder(finish: agent_loop.Finish) -> decode.Decoder(agent_loop.Completion) {
  let raw = {
    use id <- decode.field("id", decode.string)
    use name <- decode.field("name", decode.string)
    use arguments <- decode.field("arguments", decode.string)
    decode.success(agent_loop.tool_call(id:, name:, arguments:))
  }
  use text <- decode.field("content", decode.string)
  use reasoning <- decode.field("reasoning", decode.string)
  use calls <- decode.field("tool_calls", decode.list(raw))
  decode.success(agent_loop.completion(text, reasoning, calls, finish))
}
