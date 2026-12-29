//// Immutable prepared metadata. The review of a private question shows the
//// method and destination here, and the body only on the owner's private view.

import gleam/bool
import gleam/dynamic/decode
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{None}
import gleam/result
import gleam/string
import hub/approval_target
import hub/keyed_get.{type Failure, type Request, Denied, NeedsHuman, Request}

const limit = 4096

pub const tool = "sandbox.keyed_write"

const private_prefix = "keyed-json:"

pub type Action {
  Action(request: Request, sandbox: String, claim: Int, stamp: String)
}

pub fn describe(
  action: Action,
  private_review: Bool,
) -> Result(String, Failure) {
  let request = action.request
  use <- bool.guard(!private_review && request.body != None, Error(NeedsHuman))
  let number = int.to_string(action.claim)
  let public = [
    #("method", json.string(request.method)),
    #("destination", json.string("https://" <> request.host <> request.path)),
  ]
  let #(binding, shown) = case private_review {
    True -> #(
      private_prefix
        <> json.to_string(json.array(
        [action.stamp, number, request.key, action.sandbox],
        json.string,
      )),
      public,
    )
    False -> #(
      action.stamp <> ":" <> number,
      list.append(public, [
        #("grant", json.string(request.key)),
        #("sandbox", json.string(action.sandbox)),
        #("body", json.null()),
      ]),
    )
  }
  let text = approval_target.bind(json.to_string(json.object(shown)), binding)
  case string.code_unit_size(text) <= limit {
    True -> Ok(text)
    False -> Error(NeedsHuman)
  }
}

pub fn is_private(arguments: String) -> Bool {
  string.starts_with(arguments, "@route:" <> private_prefix)
}

pub fn read(text: String) -> Result(Action, Failure) {
  use <- bool.guard(string.code_unit_size(text) > limit, Error(Denied))
  use #(binding, shown) <- result.try(case string.split_once(text, "\n") {
    Ok(#("@route:" <> binding, shown)) -> Ok(#(binding, shown))
    _ -> Error(Denied)
  })
  use #(stamp, number, key, sandbox) <- result.try(metadata(binding, shown))
  use claim <- result.try(int.parse(number) |> result.replace_error(Denied))
  let decoder = {
    use method <- decode.field("method", decode.string)
    use destination <- decode.field("destination", decode.string)
    decode.success(#(method, destination))
  }
  use #(method, destination) <- result.try(
    json.parse(shown, decoder) |> result.replace_error(Denied),
  )
  use #(host, path) <- result.try(case destination {
    "https://" <> literal ->
      string.split_once(literal, "/") |> result.replace_error(Denied)
    _ -> Error(Denied)
  })
  let action =
    Action(Request(key, host, method, "/" <> path, None), sandbox, claim, stamp)
  use <- bool.guard(
    describe(action, is_private(text)) != Ok(text),
    Error(Denied),
  )
  Ok(action)
}

fn metadata(
  binding: String,
  shown: String,
) -> Result(#(String, String, String, String), Failure) {
  case binding {
    "keyed-json:" <> private ->
      case json.parse(private, decode.list(decode.string)) {
        Ok([stamp, number, key, sandbox]) -> Ok(#(stamp, number, key, sandbox))
        _ -> Error(Denied)
      }
    _ -> {
      use #(stamp, number) <- result.try(
        string.split_once(binding, ":") |> result.replace_error(Denied),
      )
      let decoder = {
        use key <- decode.field("grant", decode.string)
        use sandbox <- decode.field("sandbox", decode.string)
        decode.success(#(stamp, number, key, sandbox))
      }
      json.parse(shown, decoder) |> result.replace_error(Denied)
    }
  }
}
