//// What the steps of an import share.

import gleam/bit_array
import gleam/crypto
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/set
import gleam/string
import hub/platform_import/report.{type Entry, type Fate, type Section}
import pog
import rights
import storage

/// Why the whole import stops: nothing of it is kept.
pub type Stopped {
  Stopped(detail: String)
}

/// What one step adds to the report.
pub type Part {
  Part(entries: List(Entry), notes: List(String))
}

pub const nothing = Part(entries: [], notes: [])

pub fn join(parts: List(Part)) -> Part {
  Part(
    entries: list.flat_map(parts, fn(part) { part.entries }),
    notes: list.flat_map(parts, fn(part) { part.notes }),
  )
}

/// Why one record is left out, in words for the report.
pub type Reason {
  Reason(text: String)
}

/// A person of the file as they are here. `shut_out` also when only the file
/// says so.
pub type Known {
  Known(id: String, shut_out: Bool)
}

/// The people of the file by their ids there, with why one is not here.
pub type People =
  Dict(String, Result(Known, Reason))

pub fn person(people: People, id: String) -> Result(Known, Reason) {
  case dict.get(people, id) {
    Ok(Ok(known)) -> Ok(known)
    Ok(Error(Reason(_))) ->
      Error(Reason("its person " <> quoted(id) <> " was left out"))
    Error(Nil) -> Error(Reason("the file has no person " <> quoted(id)))
  }
}

/// The same id for the same record of the same source, in this import and in a
/// later one. 32 characters that every module takes as an id.
pub fn key(source: String, names: List(String)) -> String {
  // The length keeps two lists of names apart.
  let text =
    [source, ..names]
    |> list.map(fn(name) { int.to_string(string.length(name)) <> ":" <> name })
    |> string.concat
  crypto.hash(crypto.Sha256, <<text:utf8>>)
  |> bit_array.base16_encode
  |> string.lowercase
  |> string.slice(at_index: 0, length: 32)
}

/// A name of the file for the report: it must not steer a terminal.
pub fn quoted(name: String) -> String {
  string.inspect(name)
}

pub fn entry(section: Section, record: String, fate: Fate) -> Entry {
  report.Entry(section:, record: quoted(record), fate:)
}

/// The records with whether an earlier one of the file has the same name.
pub fn once(records: List(a), name: fn(a) -> b) -> List(#(a, Bool)) {
  list.fold(records, #(set.new(), []), fn(seen, record) {
    let #(names, done) = seen
    let named = name(record)
    #(set.insert(names, named), [#(record, set.contains(names, named)), ..done])
  }).1
  |> list.reverse
}

pub const twice = "the file has it twice"

pub fn no_team(name: String) -> Reason {
  Reason("there is no team " <> quoted(name) <> " here")
}

/// Whether the scope is here. A name that no team can have is none.
pub fn scope_exists(
  transaction: pog.Connection,
  scope: String,
) -> Result(Bool, Stopped) {
  case rights.scope_exists(rights.postgres(transaction), scope:) {
    Ok(exists) -> Ok(exists)
    Error(rights.Invalid(_)) | Error(rights.NotFound) -> Ok(False)
    Error(rights.Denied as refusal)
    | Error(rights.TeamExists as refusal)
    | Error(rights.RoleChanged as refusal)
    | Error(rights.LastAdministrator as refusal)
    | Error(rights.AdministratorExists as refusal)
    | Error(rights.TryAgain as refusal)
    | Error(rights.Failed(..) as refusal) ->
      Error(Stopped("rights: " <> string.inspect(refusal)))
  }
}

/// Why `part` took back what its work wrote.
pub type Undo(reason) {
  /// This record is left out, and the import goes on.
  Undo(reason)
  Broke(Stopped)
}

/// A part of the transaction of the import: all that `work` writes, or nothing.
pub fn part(
  transaction: pog.Connection,
  work: fn(pog.Connection) -> Result(value, Undo(reason)),
) -> Result(Result(value, reason), Stopped) {
  let done =
    storage.transaction(
      transaction,
      on_failure: fn(failure) { Broke(Stopped(string.inspect(failure))) },
      run: work,
    )
  case done {
    Ok(value) -> Ok(Ok(value))
    Error(Undo(reason)) -> Ok(Error(reason))
    Error(Broke(stopped)) -> Error(stopped)
  }
}
