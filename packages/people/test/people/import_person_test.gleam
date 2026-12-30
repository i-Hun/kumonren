import people
import people/import_person/handler
import people/test_database
import person_imports

fn command(issuer: String, subject: String) -> handler.Command {
  handler.Command(id: "id", issuer:, subject:, name: "  ", shut_out: False)
}

pub fn a_person_without_a_name_is_shown_by_subject_test() -> Nil {
  let assert Ok(command) = handler.prepare(command("https://idp", "ann"))
  assert command.name == "ann"
}

pub fn invalid_imports_are_refused_before_contacting_the_database_test() -> Nil {
  use database <- test_database.with_unavailable
  let add = fn(issuer, subject) {
    person_imports.person(
      database,
      issuer:,
      subject:,
      name: "  ",
      shut_out: False,
    )
  }
  assert add("", "ann") == Error(person_imports.NotIdentified)
  assert add("https://idp", " ") == Error(person_imports.NotIdentified)
  assert add("https://idp", "ann\u{0000}")
    == Error(person_imports.NotIdentified)
  assert add("local", " ") == Error(person_imports.NotIdentified)
  assert add("local", "local") == Error(person_imports.LocalIssuer)
  assert add("https://idp", "ann")
    == Error(person_imports.Refused(people.TryAgain("database")))
}
