//// Which files are taken and under what name, with a fake store.

import files/domain.{type NewFile}
import files/keep_file/handler
import files/ports.{type Store, Store}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

/// A person who keeps so many bytes and not this file.
fn keeping(used: Int) -> Store {
  let has = fn(_) { Ok(False) }
  let add = fn(_, _) { Ok(Nil) }
  Store(has:, used: fn(_) { Ok(used) }, add:)
}

/// The test fails when the handler asks for anything.
fn untouched() -> Store {
  let has = fn(_) { panic as "has" }
  let used = fn(_) { panic as "used" }
  let add = fn(_, _) { panic as "add" }
  Store(has:, used:, add:)
}

fn keep(
  store: Store,
  turn_id: Option(String),
  name: String,
  content: BitArray,
) -> Result(domain.File, handler.Refusal) {
  keep_within(store, handler.Limited, turn_id, name, content)
}

fn keep_within(
  store: Store,
  limit: handler.Limit,
  turn_id: Option(String),
  name: String,
  content: BitArray,
) -> Result(domain.File, handler.Refusal) {
  let checked =
    handler.check(
      store,
      limit,
      session_id: "s",
      person_id: "p",
      turn_id:,
      name:,
      content:,
    )
  case checked {
    Ok(handler.New(new)) -> handler.keep(store, limit, new, "object")
    Ok(handler.There(file)) -> Ok(file)
    Error(refusal) -> Error(refusal)
  }
}

fn kept_name(name: String) -> Result(String, handler.Refusal) {
  keep(keeping(0), None, name, <<"a":utf8>>)
  |> result.map(fn(file) { file.name })
}

pub fn a_name_is_the_last_part_of_a_path_on_one_line_test() -> Nil {
  use #(given, expected) <- list.each([
    #("report.csv", "report.csv"),
    #("отчёт за май.xlsx", "отчёт за май.xlsx"),
    #("/sandbox/out/report.csv", "report.csv"),
    #("..\\..\\report.csv", "report.csv"),
    #("../../.ssh/authorized_keys", "authorized_keys"),
    #("a\r\nb\u{0000}\u{0085}.csv", "ab.csv"),
    // Shown as "annexe.pdf" by a reader who follows the mark.
    #("ann\u{202E}fdp.exe", "annfdp.exe"),
    #("a\u{200B}\u{FEFF}\u{2066}.csv", "a.csv"),
    #("  a b  ", "a b"),
    #("-rf", "-rf"),
  ])
  assert kept_name(given) == Ok(expected)
}

pub fn a_name_that_names_no_file_is_refused_before_the_store_test() -> Nil {
  use name <- list.each(["", " ", ".", "..", "out/", "a/..", "\u{202E}", "\n"])
  assert keep(untouched(), None, name, <<"a":utf8>>)
    == Error(handler.Rejected(domain.InvalidName))
}

pub fn a_long_name_keeps_its_end_test() -> Nil {
  let assert Ok(latin) = kept_name(string.repeat("a", 5000) <> ".xlsx")
  assert latin == string.repeat("a", 195) <> ".xlsx"
  let assert Ok(cyrillic) = kept_name(string.repeat("я", 5000) <> ".xlsx")
  assert string.ends_with(cyrillic, "я.xlsx")
  assert string.code_unit_size(cyrillic) <= 200
}

pub fn the_size_has_two_ends_test() -> Nil {
  let largest = <<0:size({ domain.byte_limit * 8 })>>
  let assert Ok(file) = keep(keeping(0), None, "a", largest)
  assert file.bytes == domain.byte_limit
  assert keep(untouched(), None, "a", <<largest:bits, 0>>)
    == Error(handler.Rejected(domain.TooLarge))
  assert keep(untouched(), None, "a", <<>>)
    == Error(handler.Rejected(domain.Empty))
}

pub fn a_person_has_a_limited_room_test() -> Nil {
  let almost = domain.person_limit - 3
  let assert Ok(_) = keep(keeping(almost), None, "a", <<"abc":utf8>>)
  assert keep(keeping(almost), None, "a", <<"abcd":utf8>>)
    == Error(handler.NoRoom)
}

pub fn a_paid_file_needs_no_room_test() -> Nil {
  let full = keeping(domain.person_limit)
  let assert Ok(_) =
    keep_within(full, handler.Paid, Some("t"), "a", <<"abc":utf8>>)
  assert handler.has_room(full, "p", 1) == Ok(False)
  assert handler.has_room(keeping(domain.person_limit - 1), "p", 1) == Ok(True)
}

/// Others of the person may have written between the two steps.
pub fn the_second_step_looks_again_test() -> Nil {
  let assert Ok(handler.New(new)) =
    handler.check(
      keeping(0),
      handler.Limited,
      session_id: "s",
      person_id: "p",
      turn_id: None,
      name: "a",
      content: <<"a":utf8>>,
    )
  assert handler.keep(
      keeping(domain.person_limit),
      handler.Limited,
      new,
      "object",
    )
    == Error(handler.NoRoom)
  let there = Store(..untouched(), has: fn(_) { Ok(True) })
  assert handler.keep(there, handler.Limited, new, "object") == Ok(new.file)
}

pub fn a_file_that_is_there_needs_no_room_test() -> Nil {
  let full =
    Store(..untouched(), has: fn(new: NewFile) { Ok(new.file.name == "a") })
  let assert Ok(file) = keep(full, None, "a", <<"abc":utf8>>)
  assert keep(full, None, "x/a", <<"abc":utf8>>) == Ok(file)
}

/// The id tells files apart by turn, name and content, and by nothing else.
pub fn the_same_file_has_the_same_id_test() -> Nil {
  let id = fn(turn_id, name, content) {
    let assert Ok(file) = keep(keeping(0), turn_id, name, content)
    file.id
  }
  let ids = [
    id(None, "a", <<"1":utf8>>),
    id(None, "a", <<"2":utf8>>),
    id(None, "b", <<"1":utf8>>),
    id(Some("t"), "a", <<"1":utf8>>),
    id(Some("u"), "a", <<"1":utf8>>),
  ]
  assert list.unique(ids) == ids
  assert id(Some("t"), "a", <<"1":utf8>>) == id(Some("t"), "a", <<"1":utf8>>)
}

pub fn a_failure_of_the_store_is_named_test() -> Nil {
  use error <- list.each([
    ports.StoreUnavailable,
    ports.StoreDefect("no table"),
  ])
  use store <- list.each([
    Store(..keeping(0), has: fn(_) { Error(error) }),
    Store(..keeping(0), used: fn(_) { Error(error) }),
    Store(..keeping(0), add: fn(_, _) { Error(error) }),
  ])
  assert keep(store, None, "a", <<"a":utf8>>) == Error(handler.NotStored(error))
}
