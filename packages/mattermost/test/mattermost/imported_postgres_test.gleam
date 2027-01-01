//// Imported links and the floor of an import on a real database.

import gleam/option.{None, Some}
import mattermost
import mattermost/database
import mattermost_imports

pub fn an_imported_link_is_made_once_test() -> Nil {
  use store, database <- database.with_store
  let account = database.fresh()
  let person = database.fresh()
  let link = fn() {
    mattermost_imports.link(
      database,
      surface: mattermost.on_mattermost,
      account:,
      person:,
    )
  }
  assert link() == Ok(mattermost_imports.Linked)
  assert mattermost.person_of(store, account) == Ok(Some(person))
  assert link() == Ok(mattermost_imports.AlreadyLinked)
  assert mattermost_imports.link(
      database,
      surface: mattermost.on_mattermost,
      account:,
      person: database.fresh(),
    )
    == Ok(mattermost_imports.AccountTaken)
  assert mattermost_imports.link(
      database,
      surface: mattermost.on_mattermost,
      account: database.fresh(),
      person:,
    )
    == Ok(mattermost_imports.PersonHasAnother)
  // Removed here: a repeated import does not bring it back.
  let assert Ok(_) = mattermost.unlink(store, person)
  assert link() == Ok(mattermost_imports.ImportedBefore)
  assert mattermost.person_of(store, account) == Ok(None)
}

pub fn after_an_import_nothing_older_is_read_test() -> Nil {
  use store, database <- database.with_store
  database.forget_floor(database)
  let channel = database.fresh()
  let assert Ok(_) =
    mattermost_imports.read_from_now(database, overlap_ms: 1000)
  let assert Ok(floor) = mattermost.floor(store)
  assert floor > 1_700_000_000_000
  assert mattermost.cursor(store, channel) == Ok(floor)
  let assert Ok(_) = mattermost_imports.read_from_now(database, overlap_ms: 0)
  assert mattermost.floor(store) == Ok(floor)
  database.forget_floor(database)
}
