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

type Away {
  Away
}

pub fn an_exchange_with_an_answer_is_written_test() -> Nil {
  assert handler.handle(fn(command) { Ok(command.id) }, command("Here."))
    == Ok("m1")
  assert handler.handle(fn(_) { Error(Away) }, command("Here."))
    == Error(handler.Failed(Away))
}

pub fn an_exchange_without_an_answer_writes_nothing_test() -> Nil {
  let never = fn(_) -> Result(Nil, Away) { panic as "written" }
  assert handler.handle(never, command(" "))
    == Error(handler.Invalid(domain.EmptyAnswer))
  assert handler.handle(never, command("a\u{0000}"))
    == Error(handler.Invalid(domain.NullCharacter))
}
