import gleam/io
import gleam/string

pub type Hub

pub type Access {
  Member
  Guest
}

pub type Context {
  Question
  Observed(call: String, code: String)
}

pub type Failure {
  Denied
  Down
  Timeout
  Invalid
  Limit
  Unavailable
}

pub type Report {
  Report(
    hub: String,
    engine: String,
    reads: Int,
    result: Result(String, Failure),
  )
}

pub type Model =
  fn(Context) -> Result(String, Failure)

@external(erlang, "loop_ffi", "start")
pub fn start(code: String) -> Hub

@external(erlang, "loop_ffi", "stop")
pub fn stop(hub: Hub) -> Nil

@external(erlang, "loop_ffi", "turn")
pub fn turn(hub: Hub, access: Access, model: Model, milliseconds: Int) -> Report

// Called by the Hub before spawning an Engine, and again at the read boundary.
pub fn permit(access: Access, call: String) -> Bool {
  case access, call {
    Member, "READ atlas" -> True
    _, _ -> False
  }
}

pub fn engine(model: Model, read: fn(String) -> Result(String, Failure)) {
  case model(Question) {
    Error(e) -> Error(e)
    Ok(call) ->
      case read(call) {
        Error(e) -> Error(e)
        Ok(code) ->
          case model(Observed(call, code)) {
            Error(e) -> Error(e)
            Ok("READ atlas") -> Error(Limit)
            Ok("FINAL " <> answer) if answer == code -> Ok(answer)
            _ -> Error(Invalid)
          }
      }
  }
}

@external(erlang, "loop_ffi", "live")
fn live(context: Context) -> Result(String, Failure)

@external(erlang, "loop_ffi", "code")
fn fresh_code() -> String

@external(erlang, "loop_ffi", "crash")
fn crash() -> Result(String, Failure)

pub fn main() {
  let code = fresh_code()
  let h = start(code)
  let denied = turn(h, Guest, live, 25_000)
  io.println(string.inspect(denied))
  let assert Report(pid, "-", 0, Error(Denied)) = denied
  let failed =
    turn(
      h,
      Member,
      fn(ctx) {
        case live(ctx) {
          Ok("READ atlas") -> crash()
          _ -> Error(Invalid)
        }
      },
      25_000,
    )
  io.println(string.inspect(failed))
  let assert Report(before, dead, 0, Error(Down)) = failed
  let recovered = turn(h, Member, live, 25_000)
  io.println(string.inspect(recovered))
  let assert Report(after, fresh, 1, Ok(answer)) = recovered
  assert code == answer
    && pid == before
    && before == after
    && dead != fresh
    && fresh != pid
  stop(h)
}
