import people/import_person/handler

fn command(issuer: String, subject: String) -> handler.Command {
  handler.Command(id: "id", issuer:, subject:, name: "  ", shut_out: False)
}

type Away {
  Away
}

fn never(_: handler.Command) -> Result(String, Away) {
  panic as "written"
}

pub fn a_person_is_known_by_issuer_and_subject_test() -> Nil {
  // Without a name the subject is shown.
  assert handler.handle(
      fn(written) { Ok(written.name) },
      command("https://idp", "ann"),
    )
    == Ok("ann")
  assert handler.handle(fn(_) { Error(Away) }, command("https://idp", "ann"))
    == Error(handler.Failed(Away))
  assert handler.handle(never, command("", "ann"))
    == Error(handler.NotIdentified)
  assert handler.handle(never, command("https://idp", " "))
    == Error(handler.NotIdentified)
  assert handler.handle(never, command("local", "local"))
    == Error(handler.LocalIssuer)
}
