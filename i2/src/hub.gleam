import db
import gleam/result
import identity
import types

pub type Hub {
  Hub
}

pub type Doc {
  Doc(name: String, text: String, digest: String)
}

pub type Policy {
  Policy(names: List(String), values: List(String))
}

pub type Admitted {
  Admitted(turn_token: String, turn_id: String)
}

pub type Reports {
  Reports(a: String, b: String)
}

@external(erlang, "hub_ffi", "start")
fn start_ffi(pair_dir: String) -> Result(Hub, types.Failure)

@external(erlang, "hub_ffi", "stop")
fn stop_ffi() -> Nil

@external(erlang, "hub_ffi", "read")
fn read_ffi(
  hub: Hub,
  tool: String,
  report: String,
  trial_id: String,
) -> Result(Doc, types.Failure)

@external(erlang, "hub_ffi", "policy")
fn policy_ffi() -> Policy

@external(erlang, "hub_ffi", "reports")
fn reports_ffi() -> Reports

pub const model = "byteplus/deepseek-v4-1-flash-economy-261214"

pub const read_tool = "atlas.read"

pub const principal = "owner"

pub const agent = "atlas-comparer"

pub const session_ttl_seconds = 900

pub const hold_amount_micro = 200_000

pub fn start(pair_dir: String) -> Result(Hub, types.Failure) {
  start_ffi(pair_dir)
}

pub fn stop(_hub: Hub) -> Nil {
  stop_ffi()
}

pub fn policy(_hub: Hub) -> Policy {
  policy_ffi()
}

pub fn reports(_hub: Hub) -> Reports {
  reports_ffi()
}

pub fn read(
  hub: Hub,
  session_token: String,
  tool: String,
  report: String,
  trial_id: String,
) -> Result(Doc, types.Failure) {
  use s <- result.try(identity.verify_session(session_token))
  case s.agent == agent && s.principal == principal && tool == read_tool {
    True -> read_ffi(hub, tool, report, trial_id)
    False -> Error(types.Denied)
  }
}

pub fn admit(
  session_token: String,
  trial_id: String,
) -> Result(Admitted, types.Failure) {
  use s <- result.try(identity.verify_session(session_token))
  case s.agent == agent && s.principal == principal {
    True -> {
      let jti = identity.new_id("jti")
      let turn_id = identity.new_id("turn")
      let #(turn_token, claims_json) = identity.token_mint(trial_id, jti, model)
      let hold_id = identity.new_id("hold")
      use Nil <- result.try(db.admit(
        identity.new_id("ev"),
        trial_id,
        turn_id,
        jti,
        claims_json,
        hold_id,
        hold_amount_micro,
        model,
      ))
      Ok(Admitted(turn_token, turn_id))
    }
    False -> Error(types.Denied)
  }
}

pub fn report_names(hub: Hub) -> List(String) {
  let r = reports(hub)
  [r.a, r.b]
}

pub fn policy_lists(hub: Hub) -> #(List(String), List(String)) {
  let p = policy(hub)
  #(p.names, p.values)
}
