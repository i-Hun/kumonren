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
  Output(usage: db.Usage, text: String, model_actual: String)
}

pub const price_version = "p1"

pub const max_tokens = 512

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
  input_json: String,
) -> Result(Output, types.Failure) {
  use claims <- result.try(identity.verify_token(turn_token))
  use Nil <- result.try(authorize(claims, trial_id, model))
  case db.turn_active(claims.jti, trial_id) {
    False -> Error(types.Denied)
    True -> {
      let request_id = identity.new_id("req")
      let bytes = gleam_byte_size(input_json)
      let input_bound = int.max(1, { bytes + 3 } / 4)
      let maximum = { input_bound + 1 } / 2 + max_tokens * 2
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
            input_bound,
            res,
            route.call(request_id, model, input_json),
          )
        }
        True -> {
          let route_result = route.call(request_id, model, input_json)
          use res <- result.try(reserve())
          settle_with(request_id, model, input_bound, res, route_result)
        }
      }
    }
  }
}

fn settle_with(
  request_id: String,
  model: String,
  input_bound: Int,
  res: db.Reservation,
  route_result: Result(route.RouteOutput, types.Failure),
) -> Result(Output, types.Failure) {
  case route_result {
    Ok(out) -> {
      let out_tokens = int.max(1, { out.output_bytes + 3 } / 4)
      let cost = { input_bound + 1 } / 2 + out_tokens * 2
      let evidence =
        "idle_tx="
        <> int.to_string(out.idle_tx)
        <> ";model="
        <> out.model_actual
      use usage <- result.try(db.settle(
        identity.new_id("ev"),
        request_id,
        "completed",
        False,
        input_bound,
        out_tokens,
        0,
        cost,
        model,
        out.model_actual,
        out.route,
        evidence,
      ))
      Ok(Output(usage, out.output, out.model_actual))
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
        "local/rule-compare-v1",
        "transport_failed",
      ))
      Error(types.Unavailable)
    }
  }
}

fn gleam_byte_size(text: String) -> Int {
  bit_array.byte_size(bit_array.from_string(text))
}
