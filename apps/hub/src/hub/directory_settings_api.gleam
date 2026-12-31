//// An administrator changes what the hub takes from the company directory, and
//// makes and removes its keys. A key is shown once.

import audit
import directory_settings
import gleam/bool
import gleam/dynamic/decode.{type Decoder}
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import hub/context.{type Context}
import hub/directory_change
import hub/reply
import hub/sign_in_answer.{Directory, Store, Unknown}
import people.{type Person}
import storage
import wisp.{type Request, type Response}

const directory_action = "directory.settings.changed"

/// `settings` are null to go back to those of the environment.
fn directory_decoder() -> Decoder(
  #(Option(directory_settings.Settings), Option(Int)),
) {
  use revision <- decode.field("revision", decode.optional(decode.int))
  use settings <- decode.field(
    "settings",
    decode.optional({
      use claim <- decode.field("claim", decode.string)
      let texts = decode.list(decode.string)
      use groups <- decode.field("role_groups", texts)
      use allowed <- decode.field("allowed_groups", texts)
      decode.success(directory_settings.settings(
        claim,
        groups,
        allowed,
        option.unwrap(revision, 0),
      ))
    }),
  )
  decode.success(#(settings, revision))
}

pub fn save(
  request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  use #(settings, revision) <- sign_in_answer.body(request, directory_decoder())
  sign_in_answer.either({
    use _ <- result.try(sign_in_answer.allowed(
      context,
      person,
      directory_action,
    ))
    let action =
      sign_in_answer.noted(
        person,
        directory_action,
        "directory",
        case settings {
          None -> [#("from", audit.Code("environment"))]
          Some(settings) -> [
            #("from", audit.Code("web")),
            #("role_groups", audit.Number(list.length(settings.role_groups))),
            #(
              "allowed_groups",
              audit.Number(list.length(settings.allowed_groups)),
            ),
          ]
        },
      )
    directory_change.save(context, person, settings, revision, action)
    |> result.map(fn(_) { wisp.response(204) })
    |> result.map_error(Directory)
  })
}

pub fn add_key(
  _request: Request,
  context: Context,
  person: Person,
  _values: List(String),
) -> Response {
  let action = "directory.key.added"
  sign_in_answer.either({
    use _ <- result.try(sign_in_answer.allowed(context, person, action))
    use transaction <- storage.transaction(context.database, Store)
    use #(id, key) <- result.try(
      directory_settings.new_key(transaction) |> result.map_error(Store),
    )
    sign_in_answer.noted(person, action, "directory-key/" <> id, [])
    |> audit.record_action(transaction, _)
    |> result.replace(reply.ok(
      [#("id", json.string(id)), #("key", json.string(key))],
      201,
    ))
    |> result.map_error(Store)
  })
}

pub fn remove_key(
  _request: Request,
  context: Context,
  person: Person,
  values: List(String),
) -> Response {
  let id = string.concat(values)
  let action = "directory.key.removed"
  sign_in_answer.either({
    use _ <- result.try(sign_in_answer.allowed(context, person, action))
    use transaction <- storage.transaction(context.database, Store)
    use found <- result.try(
      directory_settings.remove_key(transaction, id)
      |> result.map_error(Store),
    )
    use <- bool.guard(!found, Error(Unknown))
    sign_in_answer.noted(person, action, "directory-key/" <> id, [])
    |> audit.record_action(transaction, _)
    |> result.replace(wisp.response(204))
    |> result.map_error(Store)
  })
}
