import jobs/domain.{Claim, Close, Done, Failed, GiveUp, Postpone, Retry}
import jobs/finish/handler
import jobs/ports.{JobStore}

fn attempt(number: Int) -> domain.Claim {
  Claim(queue: "mail", key: "m-1", payload: "", attempt: number, attempts: 3)
}

pub fn finished_work_closes_the_job_test() {
  assert domain.ending(attempt(1), Done) == Close(domain.Succeeded, "")
}

pub fn pause_grows_with_every_attempt_test() {
  assert domain.ending(attempt(1), Retry("busy")) == Postpone(2, "busy")
  assert domain.ending(attempt(2), Retry("busy")) == Postpone(4, "busy")
}

pub fn last_attempt_is_not_repeated_test() {
  assert domain.ending(attempt(3), Retry("busy")) == Close(Failed, "busy")
}

pub fn giving_up_leaves_no_attempt_test() {
  assert domain.ending(attempt(1), GiveUp("bad")) == Close(Failed, "bad")
}

pub fn long_pause_has_a_limit_test() {
  let claim = Claim(..attempt(60), attempts: 100)
  assert domain.ending(claim, Retry("busy")) == Postpone(300, "busy")
}

pub fn lost_claim_is_told_test() {
  let store =
    JobStore(claim: fn(_, _) { panic }, finish: fn(_, _) { Ok(False) })
  assert handler.handle(store, attempt(1), Done) == Error(handler.ClaimLost)
}
