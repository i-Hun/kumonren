//// An installation level is not a restorable limit of a team or card.

import gleam/list
import gleam/string
import hub/rights_file

pub fn critical_is_not_a_team_or_card_limit_in_a_rights_file_test() -> Nil {
  use scope <- list.each([["team/ops"], ["team/ops", "card-1"]])
  let line = fn(level) { ["autonomy-limit", ..list.append(scope, [level])] }
  let file = fn(level) {
    rights_file.write([["protections", "1"], line(level)])
  }
  let assert Ok(_) = rights_file.parse(file("reversible"))
  assert rights_file.parse(file("critical"))
    == Error(rights_file.UnknownLine(string.join(line("critical"), "\t")))
}
