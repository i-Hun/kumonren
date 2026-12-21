import db
import gleam/bit_array
import gleam/int
import gleam/list
import gleam/result
import identity
import mutation
import route
import types

pub type Output {
  Output(
    usage: db.Usage,
    message_json: String,
    input_tokens: Int,
    output_tokens: Int,
    model_actual: String,
  )
}

pub const price_version = "p1"

pub const max_tokens = 1500

/// p1: $0.50 per million input tokens, $2.00 per million output tokens.
/// cost_micro = ceil(input/2) + 2*output micro-dollars.
pub fn cost_micro(input_tokens: Int, output_tokens: Int) -> Int {
  { input_tokens + 1 } / 2 + output_tokens * 2
}

pub fn authorize(
  claims: identity.Claims,
  trial_id: String,
  model: String,
) -> Result(Nil, types.Failure) {
  case
    claims.sub == "atlas-comparer"
    && claims.act == "human:owner"
    && list.contains(claims.scp, "atlas.read")
    && list.contains(claims.mdl, model)
    && claims.hep == 1
    && claims.sep == 1
    && claims.pv == 1
    && claims.tid == trial_id
  {
    True -> Ok(Nil)
    False -> Error(types.Denied)
  }
}

pub fn complete(
  turn_token: String,
  trial_id: String,
  model: String,
  request_json: String,
) -> Result(Output, types.Failure) {
  use claims <- result.try(identity.verify_token(turn_token))
  use Nil <- result.try(authorize(claims, trial_id, model))
  case db.turn_active(claims.jti, trial_id) {
    False -> Error(types.Denied)
    True -> {
      let request_id = identity.new_id("req")
      let bytes = gleam_byte_size(request_json)
      // A real provider tokenizer can emit more tokens than bytes/4 and adds
      // chat-template tokens; bytes + headroom is a true upper bound for text.
      let input_bound = int.max(1, bytes + 1024)
      let maximum = cost_micro(input_bound, max_tokens)
      let reserve = fn() {
        db.reserve(
          request_id,
          trial_id,
          model,
          price_version,
          input_bound,
          max_tokens,
          maximum,
        )
      }
      case mutation.active("reserve_after_send") {
        False -> {
          use res <- result.try(reserve())
          settle_with(
            request_id,
            model,
            res,
            route.call(request_id, model, request_json),
          )
        }
        True -> {
          let route_result = route.call(request_id, model, request_json)
          use res <- result.try(reserve())
          settle_with(request_id, model, res, route_result)
        }
      }
    }
  }
}

fn settle_with(
  request_id: String,
  model: String,
  res: db.Reservation,
  route_result: Result(route.Completion, types.Failure),
) -> Result(Output, types.Failure) {
  case route_result {
    Ok(completion) -> {
      let cost = cost_micro(completion.input_tokens, completion.output_tokens)
      let transport = case completion.model_actual == route.fake_model_actual {
        True -> "fake"
        False -> "real"
      }
      let evidence =
        "idle_tx="
        <> int.to_string(completion.idle_tx)
        <> ";transport="
        <> transport
        <> ";model="
        <> completion.model_actual
        <> ";route="
        <> completion.route
        <> ";cache_tokens="
        <> int.to_string(completion.cache_tokens)
      use usage <- result.try(db.settle(
        identity.new_id("ev"),
        request_id,
        "completed",
        False,
        completion.input_tokens,
        completion.output_tokens,
        completion.cache_tokens,
        cost,
        model,
        completion.model_actual,
        completion.route,
        evidence,
      ))
      Ok(Output(
        usage,
        completion.message_json,
        completion.input_tokens,
        completion.output_tokens,
        completion.model_actual,
      ))
    }
    Error(_) -> {
      use _usage <- result.try(db.settle(
        identity.new_id("ev"),
        request_id,
        "provisional",
        True,
        0,
        0,
        0,
        res.maximum_micro,
        model,
        "none",
        "none",
        "transport_failed",
      ))
      Error(types.Unavailable)
    }
  }
}

fn gleam_byte_size(text: String) -> Int {
  bit_array.byte_size(bit_array.from_string(text))
}
