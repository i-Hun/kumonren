//// A use compares the exact action to the one approved.

import approvals/domain
import approvals/use_once/handler

fn command(request_id: String, tool: String) -> handler.Command {
  handler.Command(request_id:, turn_id: "t-1", tool:, arguments: "{}")
}

pub fn a_use_compares_the_exact_action_test() -> Nil {
  assert handler.checked(command("r-1", "mail.send"))
    == domain.action(turn_id: "t-1", tool: "mail.send", arguments: "{}")
}

pub fn a_use_needs_a_request_id_and_tool_test() -> Nil {
  assert handler.checked(command("r-1", ""))
    == Error(domain.Invalid(field: "tool"))
  assert handler.checked(command("", "mail.send"))
    == Error(domain.Invalid(field: "request_id"))
}
