//// Public entry for a catalog with changes that are not written. The
//// slices that answer a call read it like the real one, and nothing is stored.

import gleam/bool
import gleam/dict
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import mcp_hub/catalog.{type Audience, type Switch, Entry}
import mcp_hub/key_store/postgres as key_store
import mcp_hub/ports
import mcp_hub/server_text

/// What a company server would become. `None` leaves it as it is.
pub type Change {
  Change(
    name: String,
    switch: Option(Switch),
    audience: Option(Audience),
    text: Option(String),
  )
}

const scope = "company"

/// Whether `drafted` can read this text.
pub fn readable(text: String) -> Bool {
  result.is_ok(server_text.read(text))
}

/// The names of the tools in a text, none when it cannot be read.
pub fn tools_of(text: String) -> List(String) {
  server_text.read(text)
  |> result.map(fn(server) { list.map(server.tools, fn(tool) { tool.name }) })
  |> result.unwrap([])
}

/// The catalog as it is now, read once: a preview decides every example under
/// the same texts.
pub fn snapshot(
  store: ports.Catalog,
) -> Result(ports.Catalog, ports.StoreError) {
  use entries <- result.try(store.entries())
  use all <- result.try(store.all([scope]))
  use bodies <- result.map(
    list.map(all, fn(found) { found.0 })
    |> list.append(entries, _)
    |> list.unique
    |> store.bodies,
  )
  let bodies = dict.from_list(bodies)
  let of_scopes = fn(asked) {
    case asked == [scope] {
      True -> Ok(all)
      False -> store.all(asked)
    }
  }
  ports.Catalog(..store, entries: fn() { Ok(entries) }, all: of_scopes)
  |> with_texts(fn(entry) { dict.get(bodies, entry) |> option.from_result })
}

/// `Some(None)` is a known absence; only `None` needs another read.
fn with_texts(
  store: ports.Catalog,
  lookup: fn(catalog.Entry) -> Option(Option(String)),
) -> ports.Catalog {
  let body = fn(entry) {
    case lookup(entry) {
      Some(text) -> Ok(text)
      None -> store.body(entry)
    }
  }
  let bodies = fn(entries) {
    let #(known, missing) =
      list.fold(entries, #(dict.new(), []), fn(found, entry) {
        let #(known, missing) = found
        case lookup(entry) {
          Some(text) -> #(dict.insert(known, entry, text), missing)
          None -> #(known, [entry, ..missing])
        }
      })
    use texts <- result.map(case missing {
      [] -> Ok(known)
      _ -> {
        use loaded <- result.map(store.bodies(missing))
        list.fold(loaded, known, fn(texts, pair) {
          dict.insert(texts, pair.0, pair.1)
        })
      }
    })
    use entry <- list.map(entries)
    #(entry, dict.get(texts, entry) |> result.unwrap(None))
  }
  ports.Catalog(..store, body:, bodies:)
}

/// Keys that know which servers these people connected, read once.
pub const knowing = key_store.knowing

/// Whether a server in use outside the company has this name.
pub fn taken(
  store: ports.Catalog,
  name: String,
) -> Result(Bool, ports.StoreError) {
  use entries <- result.map(store.entries())
  list.any(entries, fn(entry) { entry.name == name && entry.scope != scope })
}

/// The catalog as it would be. Only servers of the company change. A server that
/// is switched on, or that is new and has a text, is added.
pub fn drafted(store: ports.Catalog, changes: List(Change)) -> ports.Catalog {
  let change_of = fn(entry: catalog.Entry) {
    list.find(changes, fn(change) {
      change.name == entry.name && entry.scope == scope
    })
  }
  let entries = fn() {
    use now <- result.try(store.entries())
    use all <- result.map(store.all([scope]))
    let added =
      list.filter_map(changes, fn(change) {
        use <- bool.guard(
          list.any(now, fn(entry) { entry.name == change.name }),
          Error(Nil),
        )
        case list.find(all, fn(found) { { found.0 }.name == change.name }) {
          Ok(#(entry, _)) ->
            case change.switch == Some(catalog.On) {
              True -> Ok(entry)
              False -> Error(Nil)
            }
          Error(Nil) ->
            case change.text {
              Some(_) ->
                Ok(Entry(name: change.name, scope:, audience: catalog.Everybody))
              None -> Error(Nil)
            }
        }
      })
    list.append(now, added)
    |> list.filter_map(fn(entry) {
      case change_of(entry) {
        Error(Nil) -> Ok(entry)
        Ok(change) -> {
          use <- bool.guard(change.switch == Some(catalog.Off), Error(Nil))
          Ok(
            Entry(
              ..entry,
              audience: option.unwrap(change.audience, entry.audience),
            ),
          )
        }
      }
    })
  }
  ports.Catalog(..store, entries:)
  |> with_texts(fn(entry) {
    case change_of(entry) {
      Ok(Change(text: Some(text), ..)) -> Some(Some(text))
      Ok(Change(text: None, ..)) | Error(Nil) -> None
    }
  })
}

/// Why a catalog has no such tool for whoever has these scopes.
pub type Absence {
  /// No server of this name is in use.
  NoServer
  /// The server is for other people.
  NotForThem
  NoTool
}

/// Why the tool of `server` was not found.
pub fn absence(
  store: ports.Catalog,
  scopes: List(String),
  server: String,
) -> Result(Absence, ports.StoreError) {
  use entries <- result.map(store.entries())
  case list.filter(entries, fn(entry) { entry.name == server }) {
    [] -> NoServer
    found ->
      case list.any(found, catalog.open_to(_, scopes)) {
        True -> NoTool
        False -> NotForThem
      }
  }
}
