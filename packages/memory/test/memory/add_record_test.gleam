import gleam/string
import memory
import memory/db

pub fn an_added_record_is_personal_and_written_by_its_owner_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let id = db.added(conn, ann, "Ann likes short answers.")
  let assert Ok([record]) = memory.records(memory.postgres(conn), person: ann)
  assert record.record_id == id
  assert record.owner == memory.Personal(ann)
  assert record.origin == memory.Written(author: ann)
  assert record.text == "Ann likes short answers."
}

pub fn the_same_add_again_is_repeated_and_other_content_is_refused_test() -> Nil {
  use conn <- db.with_db
  let #(ann, ben) = #(db.someone(conn), db.someone(conn))
  let store = memory.postgres(conn)
  let id = db.added(conn, ann, "one")
  let again = fn(person, text) {
    memory.add(store, person:, record_id: id, text:)
  }
  assert again(ann, "one") == Ok(memory.Repeated)
  assert again(ann, "two") == Error(memory.IdReused)
  assert again(ben, "one") == Error(memory.IdReused)
  assert memory.records(store, person: ben) == Ok([])
}

pub fn a_text_is_not_empty_and_has_a_limit_test() -> Nil {
  use conn <- db.with_db
  let ann = db.someone(conn)
  let add = fn(text) {
    memory.add(
      memory.postgres(conn),
      person: ann,
      record_id: db.fresh("m"),
      text:,
    )
  }
  assert add("") == Error(memory.Invalid("text"))
  assert add(" \n ") == Error(memory.Invalid("text"))
  assert add("a\u{0000}") == Error(memory.Invalid("text"))
  assert add(string.repeat("é", 4001)) == Error(memory.Invalid("text"))
  assert add(string.repeat("é", 4000)) == Ok(memory.Applied)
  assert memory.add(
      memory.postgres(conn),
      person: ann,
      record_id: "a b",
      text: "x",
    )
    == Error(memory.Invalid("record_id"))
}
