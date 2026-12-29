//// Whether the end of a replayed run fits the end that the hub saved.

import agent_loop.{type TurnEntry}
import gleam/option.{Some}
import hub/replay/divergence
import hub/replay/final_answer
import sessions

/// Whether the replay ended as the turn did.
pub type Verdict {
  SameAnswer
  SameStop
  Differs(divergence.Cause)
}

/// The two ends after which a run goes on when it took a correction.
pub fn may_resume(end: agent_loop.TurnEnd) -> Bool {
  case end {
    agent_loop.TurnModelDenied(code:) -> code == "resume"
    agent_loop.TurnRequestLimitReached -> True
    agent_loop.TurnFinished(_)
    | agent_loop.TurnStopped
    | agent_loop.TurnPaused
    | agent_loop.TurnWaitingForHuman
    | agent_loop.TurnBudgetExhausted(_)
    | agent_loop.TurnContextTooLarge
    | agent_loop.TurnOutputLimitReached
    | agent_loop.TurnModelUnavailable
    | agent_loop.TurnJournalLost(_) -> False
  }
}

/// Whether the replay met the stop of the hub.
pub type Stop {
  Met
  NotMet
}

/// Compares the replayed end of a turn with the recorded one and says whether
/// they agree.
pub fn judge(
  terminal: sessions.State,
  end: agent_loop.TurnEnd,
  met: Stop,
  reports: List(String),
  entries: List(TurnEntry),
) -> Verdict {
  case terminal {
    sessions.Stopped -> stop(end, met)
    sessions.Done(answer:, private_draft:) ->
      case end {
        agent_loop.TurnFinished(text:) if met == NotMet ->
          case
            final_answer.check(reports, entries, text)
            == Ok(#(answer, private_draft))
          {
            True -> SameAnswer
            False -> Differs(divergence.OtherResult)
          }
        agent_loop.TurnFinished(_)
        | agent_loop.TurnStopped
        | agent_loop.TurnPaused
        | agent_loop.TurnWaitingForHuman
        | agent_loop.TurnBudgetExhausted(_)
        | agent_loop.TurnRequestLimitReached
        | agent_loop.TurnContextTooLarge
        | agent_loop.TurnOutputLimitReached
        | agent_loop.TurnModelUnavailable
        | agent_loop.TurnModelDenied(_)
        | agent_loop.TurnJournalLost(_) -> Differs(divergence.NotFinished)
      }
    sessions.Running
    | sessions.Waiting
    | sessions.Stopping
    | sessions.Failed(_) -> Differs(divergence.NotFinished)
  }
}

fn stop(end: agent_loop.TurnEnd, met: Stop) -> Verdict {
  case end {
    agent_loop.TurnStopped if met == Met -> SameStop
    agent_loop.TurnJournalLost(error) if met == Met ->
      case agent_loop.denied_code(error) {
        Some("turn_stopped") -> SameStop
        _ -> Differs(divergence.StopNotJournaled)
      }
    // A stop can reach the hub after the last journal write but before finish.
    agent_loop.TurnFinished(_) if met == NotMet -> SameStop
    agent_loop.TurnFinished(_)
    | agent_loop.TurnStopped
    | agent_loop.TurnPaused
    | agent_loop.TurnWaitingForHuman
    | agent_loop.TurnBudgetExhausted(_)
    | agent_loop.TurnRequestLimitReached
    | agent_loop.TurnContextTooLarge
    | agent_loop.TurnOutputLimitReached
    | agent_loop.TurnModelUnavailable
    | agent_loop.TurnModelDenied(_)
    | agent_loop.TurnJournalLost(_) -> Differs(divergence.NotStopped)
  }
}

/// Whether the turn ended with an answer.
pub fn done(state: sessions.State) -> Bool {
  case state {
    sessions.Done(..) -> True
    sessions.Running
    | sessions.Waiting
    | sessions.Stopping
    | sessions.Stopped
    | sessions.Failed(_) -> False
  }
}
