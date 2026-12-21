import types

pub type Claims {
  Claims(
    sub: String,
    act: String,
    scp: List(String),
    mdl: List(String),
    tid: String,
    jti: String,
    iat: Int,
    exp: Int,
    hep: Int,
    sep: Int,
    pv: Int,
  )
}

pub type SessionInfo {
  SessionInfo(session_id: String, principal: String, agent: String)
}

@external(erlang, "auth_ffi", "new_id")
pub fn new_id(prefix: String) -> String

@external(erlang, "auth_ffi", "sha256_hex")
pub fn sha256_hex(text: String) -> String

@external(erlang, "auth_ffi", "session_mint")
pub fn session_mint(
  principal: String,
  agent: String,
  ttl_seconds: Int,
) -> Result(String, types.Failure)

@external(erlang, "auth_ffi", "session_verify")
pub fn verify_session(token: String) -> Result(SessionInfo, types.Failure)

@external(erlang, "auth_ffi", "session_revoke")
pub fn revoke_session(token: String) -> Result(Nil, types.Failure)

@external(erlang, "auth_ffi", "token_mint")
pub fn token_mint(
  trial_id: String,
  jti: String,
  model: String,
) -> #(String, String)

@external(erlang, "auth_ffi", "token_verify")
pub fn verify_token(token: String) -> Result(Claims, types.Failure)
