//// What this module needs from the outside. Tests pass a fake, the application
//// passes an adapter.

/// Sends headers and a body once: no retry, no redirect. The body of the reply, or
/// an error when none came.
pub type Gateway =
  fn(List(#(String, String)), String) -> Result(String, GatewayError)

/// Why there is no reply.
pub type GatewayError {
  /// None came, or not in time. The call may have been sent.
  NoReply
  ReplyNotText
  /// The status 401, 403 or 429 in place of a reply.
  TurnedAway(status: Int)
  /// A 401 from the server itself, behind a call that the gateway admitted.
  ProviderUnauthorized
}

/// The status, the headers with small letters and the body.
pub type Answer =
  #(Int, List(#(String, String)), String)

/// Why a server itself gave no answer.
pub type AskFailure {
  TimedOut
  CertificateRefused
  Unreachable
  NotHttp
  AnswerNotText
}

/// Like `Gateway`, for a server itself.
pub type Ask =
  fn(List(#(String, String)), String) -> Result(Answer, AskFailure)

/// Who reads the answer of a tool.
pub type Reader {
  /// The model, which may get a cut answer.
  ForModel
  /// A program in the sandbox, from a file: the whole answer or an error.
  ForProgram
}
