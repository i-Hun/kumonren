import gleam/option.{None, Some}
import hub

pub fn run(turn: hub.Turn) -> Result(hub.Answer, hub.Failure) {
  case hub.recall(turn) {
    #(topic, Some(value)) -> Ok(hub.Answer(topic <> ": " <> value))
    #(_, None) -> Error(hub.Missing)
  }
}
