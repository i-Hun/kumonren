import gleam/time/timestamp
import sessions/domain
import sessions/import_exchange/handler

fn command(answer: String) -> handler.Command {
  handler.Command(
    session_id: "s",
    id: "m1",
    text: "Where is the report?",
    answer:,
    sandbox_name: "local",
    at: timestamp.from_unix_seconds(1_700_000_000),
  )
}

pub fn an_exchange_without_a_valid_answer_is_refused_test() -> Nil {
  assert handler.validate(command(" ")) == Error(domain.EmptyAnswer)
  assert handler.validate(command("a\u{0000}")) == Error(domain.NullCharacter)
}
