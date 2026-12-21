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
  Cancelled
}

pub type Answer {
  Answer(String)
}

pub type BindRequest {
  BindRequest(user: String, agent: String, family: String, ttl_seconds: Int)
}

@external(erlang, "runtime_ffi", "start")
pub fn start() -> Runtime

@external(erlang, "runtime_ffi", "bind")
pub fn bind(runtime: Runtime, request: BindRequest) -> Result(Session, Failure)

@external(erlang, "runtime_ffi", "start_agent")
pub fn start_agent(
  runtime: Runtime,
  session: Session,
  agent_id: String,
  kind: String,
  team: String,
  callable_by: List(String),
) -> Result(Agent, Failure)

@external(erlang, "runtime_ffi", "principal")
pub fn session_principal(session: Session) -> Result(String, Failure)

@external(erlang, "runtime_ffi", "session_token")
pub fn session_token(session: Session) -> String

@external(erlang, "runtime_ffi", "session_from_token")
pub fn session_from_token(token: String) -> Session

@external(erlang, "runtime_ffi", "stop")
pub fn stop(runtime: Runtime) -> Nil

@external(erlang, "runtime_ffi", "stop_session")
pub fn stop_session(session: Session) -> Result(Nil, Failure)
