//// The rules of a gate that runs apart from the launcher: the routes that the
//// launcher answers, and the gate's side of them. The token of these routes
//// opens no other, so whoever takes over the gate starts nothing and learns no
//// key.

import ffi
import gleam/bit_array
import gleam/crypto
import gleam/dynamic/decode.{type Decoder}
import gleam/http.{Post}
import gleam/http/request
import gleam/json.{type Json}
import gleam/option.{type Option, None, Some}
import gleam/result
import launcher/rule
import wisp.{type Request, type Response}

pub type Door {
  Door(token: String, rules: rule.Rules)
}

/// Answers `/v1/gate/…`. Without a door nobody is let in.
pub fn answer(
  request: Request,
  route: List(String),
  door: Option(Door),
) -> Response {
  let given = request.get_header(request, "authorization") |> result.unwrap("")
  case door {
    Some(Door(token:, rules:)) -> {
      let wanted = bit_array.from_string("Bearer " <> token)
      case crypto.secure_compare(bit_array.from_string(given), wanted) {
        True -> routed(request, route, rules)
        False -> wisp.response(401)
      }
    }
    None -> wisp.response(401)
  }
}

fn routed(
  request: Request,
  route: List(String),
  rules: rule.Rules,
) -> Response {
  case request.method, route {
    Post, ["caller"] -> {
      use address <- read(request, decode.at(["address"], decode.string))
      case rules.caller(address) {
        Ok(name) -> told([#("sandbox", json.string(name))])
        Error(rule.UnknownCaller) -> wisp.not_found()
      }
    }
    Post, ["way"] -> {
      use #(sandbox, host) <- read(request, pair())
      told([#("way", json.string(way_name(rules.way(sandbox, host))))])
    }
    Post, ["outcome"] -> {
      let decoder = {
        use pair <- decode.then(pair())
        use outcome <- decode.field("outcome", outcome())
        decode.success(#(pair, outcome))
      }
      use #(#(sandbox, host), outcome) <- read(request, decoder)
      rules.told(outcome, sandbox, host)
      wisp.no_content()
    }
    _, _ -> wisp.not_found()
  }
}

fn read(
  request: Request,
  decoder: Decoder(a),
  next: fn(a) -> Response,
) -> Response {
  use body <- wisp.require_json(request)
  case decode.run(body, decoder) {
    Ok(value) -> next(value)
    Error(_) -> wisp.unprocessable_content()
  }
}

fn told(fields: List(#(String, Json))) -> Response {
  json.object(fields) |> json.to_string |> wisp.json_response(200)
}

fn pair() -> Decoder(#(String, String)) {
  use sandbox <- decode.field("sandbox", decode.string)
  use host <- decode.field("host", decode.string)
  decode.success(#(sandbox, host))
}

fn way_name(way: rule.Way) -> String {
  case way {
    rule.Closed -> "closed"
    rule.Public -> "public"
    rule.Private -> "private"
  }
}

fn outcome_name(outcome: rule.Outcome) -> String {
  case outcome {
    rule.Refused -> "refused"
    rule.Passed -> "passed"
    rule.Missed -> "missed"
  }
}

fn outcome() -> Decoder(rule.Outcome) {
  use name <- decode.then(decode.string)
  case name {
    "refused" -> decode.success(rule.Refused)
    "passed" -> decode.success(rule.Passed)
    "missed" -> decode.success(rule.Missed)
    _ -> decode.failure(rule.Refused, "outcome")
  }
}

const timeout_ms = 5000

/// The rules as the launcher at this address has them. While it does not
/// answer, every way is closed.
pub fn of_launcher(
  url: String,
  token: String,
  log: fn(String) -> Nil,
) -> rule.Rules {
  let ask = fn(route, fields) {
    let body = json.object(fields) |> json.to_string |> bit_array.from_string
    let reply =
      ffi.http_post(
        url: url <> "/v1/gate/" <> route,
        headers: [
          #("authorization", "Bearer " <> token),
          #("connection", "close"),
        ],
        content_type: "application/json",
        body:,
        timeout_ms:,
      )
    case reply {
      Ok(#(200, _, body)) | Ok(#(204, _, body)) -> Ok(body)
      // The launcher logs an unknown caller itself.
      Ok(#(404, _, _)) -> Error(Nil)
      Ok(#(_, _, _)) | Error(_) -> {
        log("the launcher did not answer: " <> route)
        Error(Nil)
      }
    }
  }
  let word = fn(body, name) {
    use body <- result.try(body)
    json.parse_bits(body, decode.at([name], decode.string))
    |> result.replace_error(Nil)
  }
  rule.Rules(
    caller: fn(address) {
      ask("caller", [#("address", json.string(address))])
      |> word("sandbox")
      |> result.replace_error(rule.UnknownCaller)
    },
    way: fn(sandbox, host) {
      let asked =
        ask("way", [
          #("sandbox", json.string(sandbox)),
          #("host", json.string(host)),
        ])
      case word(asked, "way") {
        Ok("public") -> rule.Public
        Ok("private") -> rule.Private
        _ -> rule.Closed
      }
    },
    told: fn(outcome, sandbox, host) {
      let _ =
        ask("outcome", [
          #("sandbox", json.string(sandbox)),
          #("host", json.string(host)),
          #("outcome", json.string(outcome_name(outcome))),
        ])
      Nil
    },
  )
}
