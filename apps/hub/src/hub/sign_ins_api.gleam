//// The sign-ins of websites that a person stores for their browser, in the
//// public API. A password goes in and never comes out.

import audit
import browser
import gleam/dynamic/decode
import gleam/http.{type Method, Delete, Get, Post}
import gleam/json
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/record
import hub/reply
import mcp_vault
import people.{type Person}
import pog
import storage
import wisp.{type Request, type Response}

const not_set_up = "browser_not_set_up"

/// Each with its path below `/api/v1`.
pub fn operations() -> List(
  #(
    Method,
    List(String),
    fn(Request, Context, Person, List(String)) -> Response,
  ),
) {
  [
    #(Get, ["sign-ins"], index),
    #(Post, ["sign-ins"], save),
    #(Delete, ["sign-ins"], delete),
  ]
}

fn index(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case context.browser {
    None -> reply.problem(not_set_up, 404)
    Some(_) ->
      case browser.list(context.database, person.id) {
        Error(failure) -> failed(failure)
        Ok(logins) -> {
          let shown = fn(login: browser.Login) {
            json.object([
              #("address", json.string(login.origin)),
              #("username", json.string(login.username)),
            ])
          }
          reply.ok([#("sign_ins", json.array(logins, shown))], 200)
        }
      }
  }
}

fn save(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case context.browser {
    None -> reply.problem(not_set_up, 404)
    Some(setup) -> {
      use body <- wisp.require_json(request)
      let decoder = {
        use address <- decode.field("address", decode.string)
        use username <- decode.field("username", decode.string)
        use password <- decode.field("password", decode.string)
        decode.success(#(address, username, password))
      }
      case decode.run(body, decoder) {
        Error(_) -> reply.problem("invalid_body", 422)
        Ok(#(address, username, password)) ->
          case browser.check(address:, username:, password:) {
            Error(refusal) -> refused(refusal)
            Ok(origin) ->
              case
                mcp_vault.seal_site_password(
                  setup.vault,
                  person.id,
                  origin,
                  password,
                )
              {
                Error(failure) ->
                  reply.defect("sign-ins: " <> string.inspect(failure))
                Ok(sealed) ->
                  store(context, person.id, origin, username, sealed)
              }
          }
      }
    }
  }
}

fn store(
  context: Context,
  person: String,
  origin: String,
  username: String,
  sealed: BitArray,
) -> Response {
  let stored = {
    use transaction <- storage.transaction(context.database, fn(failure) {
      browser.NotStored(failure)
    })
    use Nil <- result.try(browser.save(
      transaction,
      person:,
      origin:,
      username:,
      sealed:,
    ))
    recorded(transaction, person, "browser.login.save")
    |> result.map_error(browser.NotStored)
  }
  case stored {
    Ok(Nil) ->
      reply.ok(
        [
          #("address", json.string(origin)),
          #("username", json.string(username)),
        ],
        201,
      )
    Error(refusal) -> refused(refusal)
  }
}

fn delete(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decode.at(["address"], decode.string)) {
    Error(_) -> reply.problem("invalid_body", 422)
    Ok(address) ->
      case browser.origin(address) {
        Error(refusal) -> refused(refusal)
        Ok(origin) -> {
          // Also when the browser is not set up: the password is stored.
          let deleted = {
            use transaction <- storage.transaction(
              context.database,
              fn(failure) { failure },
            )
            use found <- result.try(browser.delete(
              transaction,
              person: person.id,
              origin:,
            ))
            case found {
              True -> recorded(transaction, person.id, "browser.login.delete")
              False -> Ok(Nil)
            }
          }
          case deleted {
            Ok(Nil) -> wisp.response(204)
            Error(failure) -> failed(failure)
          }
        }
      }
  }
}

/// Never the address or the username: the log holds no text of a person.
fn recorded(
  transaction: pog.Connection,
  person: String,
  name: String,
) -> Result(Nil, storage.Failure) {
  record.action(
    audit.Person(person),
    None,
    name,
    "person/" <> person,
    audit.Done,
  )
  |> audit.record_action(transaction, _)
}

fn refused(refusal: browser.Refusal) -> Response {
  case refusal {
    browser.BadAddress -> reply.problem("bad_address", 422)
    browser.BadUsername -> reply.problem("bad_username", 422)
    browser.BadPassword -> reply.problem("bad_password", 422)
    browser.TooMany -> reply.problem("too_many_sign_ins", 409)
    browser.NotStored(failure) -> failed(failure)
  }
}

fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(detail) | storage.Defect(detail) ->
      reply.defect("sign-ins: " <> detail)
  }
}
