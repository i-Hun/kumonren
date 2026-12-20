pub type Hub

pub type Ticket

pub type Request {
  Request(owner: String, agent: String, key: String, payload: String)
}

pub type Mode {
  Normal
  Hold
  Rollback
  Lost
}

pub type Reply {
  Fresh(String)
  Replay(String)
  Conflict
  RolledBack
}

pub type AccessError {
  Denied
}

pub fn decide(saved: String, request: Request, answer: String) {
  case saved == request.payload {
    True -> Replay(answer)
    False -> Conflict
  }
}

pub fn model(context: String, request: Request) {
  context <> "/" <> request.payload
}

@external(erlang, "durable_ffi", "start")
pub fn start() -> Hub

@external(erlang, "durable_ffi", "submit")
pub fn submit(
  hub: Hub,
  caller: String,
  request: Request,
  mode: Mode,
) -> Result(Ticket, AccessError)

@external(erlang, "durable_ffi", "await")
pub fn await(ticket: Ticket) -> Reply

@external(erlang, "durable_ffi", "pending")
pub fn pending(ticket: Ticket) -> Bool

@external(erlang, "durable_ffi", "held")
pub fn held(ticket: Ticket) -> Nil

@external(erlang, "durable_ffi", "release")
pub fn release(ticket: Ticket) -> Nil

@external(erlang, "durable_ffi", "kill")
pub fn kill(hub: Hub) -> Nil
