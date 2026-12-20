pub type Runtime

pub type Session

pub type Agent

pub type Failure {
  Denied
  Busy
  Blocked
  Stale
  Conflict
  Unavailable
}

pub type Answer {
  Answer(String)
}

@external(erlang, "runtime_ffi", "start")
pub fn start() -> Runtime

@external(erlang, "runtime_ffi", "bind")
pub fn bind(runtime: Runtime, principal: String) -> Session

@external(erlang, "runtime_ffi", "start_agent")
pub fn start_agent(
  runtime: Runtime,
  session: Session,
  agent_id: String,
  kind: String,
  team: String,
  callable_by: List(String),
) -> Agent

@external(erlang, "runtime_ffi", "principal")
pub fn session_principal(session: Session) -> String

@external(erlang, "runtime_ffi", "stop")
pub fn stop(runtime: Runtime) -> Nil
