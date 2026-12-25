//// Ported from oh-my-pi (MIT, © Mario Zechner, Can Bölük,
//// Stencil Labs, Inc.):
//// packages/agent/src/types.ts, commit 268d05b.
////
//// What a tool is and what a call of it reports. The turn loop and the tools
//// share these types.

import gleam/json

/// The loop knows an unknown outcome by this text, so every sandbox tool has to
/// report it word for word.
pub const sandbox_unavailable_text =
  "no answer from the sandbox: the call may have run, check before you repeat it"

/// How calls of a tool may run. Shared calls run at the same time, an exclusive
/// one runs alone.
pub type ToolMode {
  Shared
  Exclusive
  /// Exclusive, and whoever serves it keeps a record of every call: a started
  /// call without a result is looked up by running it again.
  Recorded
}

/// A tool as the loop needs it: what the model is told and how its calls run.
pub type Tool {
  Tool(name: String, description: String, parameters: json.Json, mode: ToolMode)
}

/// What became of one call. The loop pairs reports and calls by `call_id`.
pub type ToolReport {
  Returned(call_id: String, content: String)
  /// Returned with an image that the hub keeps under this name.
  Showed(call_id: String, content: String, image: String)
  Errored(call_id: String, message: String)
  Aborted(call_id: String)
  /// Nothing was done: the call waits for a person.
  NeedsHuman(call_id: String)
}
