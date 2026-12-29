//// Whether a newer release exists (empty `KUMONREN_UPDATE_URL` asks nobody). The
//// hub asks in the background; a request only reads what was seen last.

import ffi
import gleam/bit_array
import gleam/erlang/process.{type Subject}
import gleam/http.{type Method, Get}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/otp/actor
import gleam/otp/static_supervisor as supervisor
import gleam/otp/supervision
import gleam/regexp
import gleam/result
import gleam/string
import gleam/uri
import hub/config
import hub/context.{type Context}
import hub/reply
import installation
import people.{type Person}
import pog
import wisp.{type Request, type Response}

const every_ms = 21_600_000

const again_ms = 3_600_000

const redirects = 5

const timeout_ms = 10_000

pub type Answer {
  Answer(status: Int, headers: List(#(String, String)), body: BitArray)
}

/// The address gave no version.
pub type Unread {
  Unread
}

pub type Get =
  fn(String) -> Result(Answer, Unread)

/// The version that the address names, after its redirects.
pub fn latest(get: Get, url: String) -> Result(String, Unread) {
  follow(get, url, redirects)
}

fn follow(get: Get, url: String, left: Int) -> Result(String, Unread) {
  use answer <- result.try(get(url))
  case answer.status {
    200 -> version(answer.body)
    301 | 302 | 303 | 307 | 308 if left > 0 -> {
      use to <- result.try(target(url, answer.headers))
      follow(get, to, left - 1)
    }
    _ -> Error(Unread)
  }
}

/// Where a redirect from `url` leads.
fn target(
  url: String,
  headers: List(#(String, String)),
) -> Result(String, Unread) {
  list.key_find(headers, "location")
  |> result.try(fn(location) {
    use base <- result.try(uri.parse(url))
    use next <- result.try(uri.parse(location))
    uri.merge(base, next)
  })
  |> result.map(uri.to_string)
  |> result.replace_error(Unread)
}

fn version(body: BitArray) -> Result(String, Unread) {
  use text <- result.try(
    bit_array.to_string(body) |> result.replace_error(Unread),
  )
  let text = case string.trim(text) {
    "v" <> rest -> rest
    other -> other
  }
  use pattern <- result.try(
    regexp.from_string("^[0-9][A-Za-z0-9._-]{0,63}$")
    |> result.replace_error(Unread),
  )
  case regexp.check(pattern, text) {
    True -> Ok(text)
    False -> Error(Unread)
  }
}

fn web(url: String) -> Result(Answer, Unread) {
  ffi.http_request(method: ffi.HttpGet, url:, headers: [], timeout_ms:)
  |> result.map(fn(reply) { Answer(reply.0, reply.1, reply.2) })
  |> result.replace_error(Unread)
}

type Check {
  Check
}

/// Adds the asking, when there is an address to ask.
pub fn add(
  tree: supervisor.Builder,
  database: pog.Connection,
) -> supervisor.Builder {
  case config.command_setting(fn(get) { get("KUMONREN_UPDATE_URL") }) {
    Some(url) if url != "" ->
      supervisor.add(tree, supervision.worker(fn() { start(database, url) }))
    _ -> tree
  }
}

fn start(
  database: pog.Connection,
  url: String,
) -> actor.StartResult(Subject(Check)) {
  actor.new_with_initialiser(1000, fn(self) {
    process.send(self, Check)
    Ok(actor.initialised(self) |> actor.returning(self))
  })
  |> actor.on_message(fn(self, _) {
    let next = case latest(web, url) {
      Ok(found) ->
        case installation.keep_latest(database, found) {
          Ok(Nil) -> every_ms
          Error(_) -> again_ms
        }
      Error(Unread) -> {
        wisp.log_warning("the latest release was not read")
        again_ms
      }
    }
    process.send_after(self, next, Check)
    actor.continue(self)
  })
  |> actor.start
}

type Operation =
  fn(Request, Context, Person, List(String)) -> Response

pub fn operations() -> List(#(Method, List(String), Operation)) {
  [#(Get, ["version"], read)]
}

/// The local user can read the installed release when one is configured.
pub fn installed_version(context: Context, person: Person) -> Option(String) {
  case person.id == people.local_user.id {
    False -> None
    True ->
      case context.installation.setting("KUMONREN_VERSION") {
        Some(version) if version != "" -> Some(version)
        _ -> None
      }
  }
}

fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let get = context.installation.setting
  answer(installed_version(context, person), get("KUMONREN_UPDATE_URL"), fn() {
    installation.latest(context.database) |> result.replace_error(Unread)
  })
}

/// The installed version and, if known, the latest release.
fn answer(
  installed: Option(String),
  url: Option(String),
  seen: fn() -> Result(String, Unread),
) -> Response {
  case installed {
    Some(installed) -> {
      let latest = case url, seen() {
        Some(url), Ok(latest) if url != "" && latest != "" -> Some(latest)
        _, _ -> None
      }
      reply.ok(
        [
          #("installed", json.string(installed)),
          #("latest", json.nullable(latest, json.string)),
        ],
        200,
      )
    }
    None -> reply.problem("not_available", 404)
  }
}
