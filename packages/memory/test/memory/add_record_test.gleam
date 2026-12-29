import gleam/list
import gleam/string
import memory
import memory/database
import memory/word_engine

pub fn an_added_record_is_personal_and_written_by_its_owner_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let id = database.added(conn, ann, "Ann likes short answers.")
  let assert Ok([record]) = memory.records(memory.postgres(conn), person: ann)
  assert record.record_id == id
  assert record.owner == memory.Personal(ann)
  assert record.origin == memory.Written(author: ann)
  assert record.text == "Ann likes short answers."
}

pub fn the_same_add_again_is_repeated_and_other_content_is_refused_test() -> Nil {
  use conn <- database.with_db
  let #(ann, ben) = #(database.someone(conn), database.someone(conn))
  let store = memory.postgres(conn)
  let id = database.added(conn, ann, "one")
  let again = fn(person, text) {
    memory.add(store, person:, record_id: id, text:)
  }
  assert again(ann, "one") == Ok(memory.Repeated)
  assert again(ann, "two") == Error(memory.IdReused)
  assert again(ben, "one") == Error(memory.IdReused)
  assert memory.records(store, person: ben) == Ok([])
}

pub fn a_text_is_not_empty_and_has_a_limit_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let add = fn(text) {
    memory.add(
      memory.postgres(conn),
      person: ann,
      record_id: database.fresh("m"),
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

/// The white space of the engines, which would refuse such a record.
pub fn a_text_of_white_space_is_blank_test() -> Nil {
  use conn <- database.with_db
  let ann = database.someone(conn)
  let add = fn(text) {
    memory.add(
      memory.postgres(conn),
      person: ann,
      record_id: database.fresh("m"),
      text:,
    )
  }
  let blank =
    [
      0x0009,
      0x000A,
      0x000B,
      0x000C,
      0x000D,
      0x001C,
      0x001D,
      0x001E,
      0x001F,
      0x0020,
      0x0085,
      0x00A0,
      0x1680,
      0x2000,
      0x2001,
      0x2002,
      0x2003,
      0x2004,
      0x2005,
      0x2006,
      0x2007,
      0x2008,
      0x2009,
      0x200A,
      0x2028,
      0x2029,
      0x202F,
      0x205F,
      0x3000,
    ]
    |> list.map(character)
  list.each([string.concat(blank), ..blank], fn(text) {
    assert add(text) == Error(memory.Invalid("text"))
    assert memory.search(
        conn,
        word_engine.start("words"),
        person: ann,
        where: memory.Everywhere,
        query: text,
        limit: 5,
      )
      == Error(memory.Invalid("query"))
  })
  // Next to them, and no white space for Python.
  use code <- list.each([0x0008, 0x000E, 0x001B, 0x0021, 0x200B, 0x200E, 0xFEFF])
  assert add(character(code)) == Ok(memory.Applied)
}

fn character(code: Int) -> String {
  let assert Ok(codepoint) = string.utf_codepoint(code)
  string.from_utf_codepoints([codepoint])
}
