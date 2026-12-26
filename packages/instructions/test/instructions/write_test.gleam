//// The write slice with a fake store.

import gleam/string
import instructions/write/handler.{
  Added, Broken, Changed, Command, Newest, NotStored, NotText, Store, Taken,
  TooLong, Unavailable,
}

/// A store with this newest version, whose next write ends as `added`.
fn store(newest: handler.Newest, added: handler.Added) -> handler.Store {
  Store(newest: fn(_) { Ok(newest) }, add: fn(_, number, text) {
    assert number == newest.number + 1
    assert text == string.trim(text)
    Ok(added)
  })
}

/// A call that must end before the database.
fn untouched() -> handler.Store {
  Store(newest: fn(_) { Error(Broken("read")) }, add: fn(_, _, _) {
    Error(Broken("write"))
  })
}

fn written(
  store: handler.Store,
  text: String,
  seen: Int,
) -> Result(Nil, handler.Refusal) {
  handler.handle(store, Command(person: "p", text:, seen:))
}

pub fn a_new_text_becomes_the_next_version_test() -> Nil {
  assert written(store(Newest(2, "Old."), Added), " New.\n", 2) == Ok(Nil)
}

pub fn the_text_in_use_writes_nothing_test() -> Nil {
  let unwritable =
    Store(..untouched(), newest: fn(_) { Ok(Newest(2, "Same.")) })
  assert written(unwritable, "Same.", 1) == Ok(Nil)
}

pub fn a_person_who_saw_an_older_version_writes_nothing_test() -> Nil {
  assert written(store(Newest(3, "Theirs."), Added), "Mine.", 2)
    == Error(Changed)
  assert written(store(Newest(2, "Old."), Taken), "New.", 2) == Error(Changed)
}

pub fn the_length_is_counted_in_characters_test() -> Nil {
  let empty = store(Newest(0, ""), Added)
  let longest = string.repeat("я", handler.max_characters)
  assert written(empty, longest, 0) == Ok(Nil)
  assert written(untouched(), longest <> "я", 0) == Error(TooLong)
  // One letter as a person sees it, two characters as the database counts.
  let accented = string.repeat("e\u{0301}", handler.max_characters / 2 + 1)
  assert written(untouched(), accented, 0) == Error(TooLong)
}

pub fn a_text_that_cannot_be_stored_is_refused_test() -> Nil {
  assert written(untouched(), "a\u{0000}b", 0) == Error(NotText)
}

pub fn a_database_that_is_away_is_told_test() -> Nil {
  let away = Store(..untouched(), newest: fn(_) { Error(Unavailable) })
  assert written(away, "New.", 0) == Error(NotStored(Unavailable))
}
