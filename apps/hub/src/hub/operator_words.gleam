//// What the command line of an operator prints when it did not do the work.

import gleam/int
import gleam/string
import hub/agent_distribution/words as distribution_words
import hub/emergency
import hub/erase
import hub/first_administrator
import hub/kept_objects
import hub/operator
import hub/platform_import/run as platform_import
import hub/replay/run
import hub/restore
import hub/shut_out
import hub/spending
import simplifile
import task_changes

pub const usage =
  "usage: gleam run -- events | replay TURN_ID | people | administrator ID | disable ID | enable ID"
  <> " | emergency on|off"
  <> " | erase ID | team ADMIN_ID NAME PERSON_ID | spend [turns] | limits"
  <> " | limit person ID MICRO|none [day|month]"
  <> " | limit team NAME MICRO|none [day|month]"
  <> " | server ..."
  <> " | keyed ... | preview-hosts RULES [HOST...]"
  <> " | settle REQUEST_ID MODEL INPUT_TOKENS OUTPUT_TOKENS COST_MICRO | audit [AFTER_ID]"
  <> " | sandboxes | objects | bucket | maintenance | rights-now | restored RIGHTS_FILE | restored --without-rights"
  <> " | rebuild-memory-index | import FILE | import-hermes PERSON_ID FILE"
  <> " | agent-distribution preview PERSON_ID URL COMMIT --reviewed SHA256 | agent-distribution apply PERSON_ID URL COMMIT --approve TOKEN"
  <> " | pin-change PERSON TASK FILE"
  <> " | settings NAME..."

/// How an offline replay ended.
pub fn replayed(outcome: run.Outcome) -> String {
  case outcome {
    run.Finished -> "Replay matched: finished"
    run.Interrupted(position:) ->
      "Replay matched: interrupted after event " <> int.to_string(position)
  }
}

/// For the terminal.
pub fn failure_to_string(failure: operator.Failure) -> String {
  case failure {
    operator.NotStored(failure)
    | operator.LogNotRead(failure)
    | operator.SandboxesNotListed(failure) -> string.inspect(failure)
    operator.PersonRefused(refusal) -> shut_out.person_refusal(refusal)
    operator.NotShutOut(failure) -> shut_out.failure_to_string(failure)
    operator.NotSwitched(failure) -> emergency.failure_to_string(failure)
    operator.NotErased(failure) -> erase.failure_to_string(failure)
    operator.PersonNotActive
    | operator.AdministratorNotNamed(first_administrator.NotActive) ->
      "this person is unknown, waiting, disabled or has to sign in first"
    operator.RightsRefused(refusal) -> string.inspect(refusal)
    operator.AdministratorNotNamed(first_administrator.AdministratorExists) ->
      "there is an administrator already, and only they appoint others"
    operator.AdministratorNotNamed(first_administrator.NoAnswer(detail:)) ->
      "no answer: " <> detail
    operator.AdministratorNotNamed(first_administrator.Defect(detail:)) ->
      detail
    operator.NotAllowed -> "Denied"
    operator.RefusalNotRecorded(failure) ->
      "Denied, and not recorded: " <> string.inspect(failure)
    operator.SpendingFailed(failure) -> spending.failure_to_string(failure)
    operator.ObjectsNotListed(failure) ->
      kept_objects.failure_to_string(failure)
    operator.RunsNotRead(failure) -> string.inspect(failure)
    operator.RestoreFailed(failure) -> restore.failure_to_string(failure)
    operator.ImportFailed(failure) -> platform_import.failure_to_string(failure)
    operator.DistributionFailed(failure) -> distribution_words.message(failure)
    operator.FileNotRead(path, reason) ->
      path <> ": " <> simplifile.describe_error(reason)
    operator.ChangeNotPinned(task_changes.Conflict) ->
      "No matching running task, or a different change is already pinned."
    operator.ChangeNotPinned(task_changes.Unavailable) ->
      "Database unavailable."
    operator.ChangeNotPinned(task_changes.Broken) -> "Could not pin the change."
  }
}
