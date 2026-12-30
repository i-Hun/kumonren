//// The person sets a delegation ceiling in their own browser.

import audit
import autonomy_store
import gleam/dict
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None}
import gleam/result
import hub/context.{type Context}
import hub/record
import hub/reply
import people.{type Person}
import storage
import wisp.{type Request, type Response}

pub fn read(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  case autonomy_store.delegation_depth(context.database, person.id) {
    Ok(depth) -> reply.ok([#("max_depth", json.int(depth))], 200)
    Error(failure) -> failed(failure)
  }
}

pub fn put(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use body <- wisp.require_json(request)
  let setting = {
    use depth <- decode.field("max_depth", decode.int)
    use fields <- decode.then(decode.dict(decode.string, decode.dynamic))
    case dict.size(fields) == 1 {
      True -> decode.success(depth)
      False -> decode.failure(depth, "a setting with only max_depth")
    }
  }
  case decode.run(body, setting) {
    Ok(depth) if depth >= 0 && depth <= autonomy_store.max_delegation_depth -> {
      let changed = {
        use tx <- storage.transaction(context.database, fn(failure) { failure })
        use Nil <- result.try(autonomy_store.set_delegation_depth(
          tx,
          person.id,
          depth,
        ))
        audit.record_action(
          tx,
          record.action(
            audit.Person(person.id),
            None,
            "autonomy.delegation_changed",
            "autonomy/delegation",
            audit.Done,
          ),
        )
      }
      case changed {
        Ok(Nil) -> wisp.response(204)
        Error(failure) -> failed(failure)
      }
    }
    Ok(_) | Error(_) -> reply.problem("invalid_body", 422)
  }
}

fn failed(failure: storage.Failure) -> Response {
  case failure {
    storage.Unavailable -> reply.problem("try_again", 503)
    storage.Constraint(detail) | storage.Defect(detail) ->
      reply.defect("delegation settings: " <> detail)
  }
}
