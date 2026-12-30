//// The decisions made from the notice's standing and the outcome of a try.

import gleam/list
import gleam/option.{None, Some}
import webhooks/deliver/decision
import webhooks/domain
import webhooks/ports.{Message}

const message =
  Message(
    notice: domain.Notice(
      key_id: "k1",
      number: 7,
      about: domain.Turn(
        turn_id: "t1",
        conversation: "orders",
        team: None,
        state: domain.Done,
      ),
      created_at: "2027-01-01T00:00:00Z",
    ),
    url: "https://hooks.example.com/in",
    salt: "salt",
    sent_at: 1_798_761_600,
  )

pub fn a_message_that_was_taken_is_finished_test() -> Nil {
  assert decision.recorded(Ok(Nil), None) == decision.Finished
}

pub fn a_message_that_was_not_taken_goes_again_test() -> Nil {
  let reason = decision.send_reason(ports.OtherStatus(500))
  assert decision.recorded(Ok(Nil), Some(reason)) == decision.Later("HTTP 500")
}

/// The program may get it twice, but never not at all.
pub fn a_record_that_is_lost_sends_the_message_again_test() -> Nil {
  let unkept = Error(ports.NotStored("away"))
  let reason = decision.send_reason(ports.OtherStatus(500))
  assert decision.recorded(unkept, None) == decision.Later("away")
  assert decision.recorded(unkept, Some(reason))
    == decision.Later("HTTP 500; away")
}

pub fn only_a_due_message_is_sent_test() -> Nil {
  assert decision.ready(Ok(ports.Due(message))) == Ok(message)
  assert decision.ready(Ok(ports.Delivered)) == Error(decision.Finished)
  assert decision.ready(Ok(ports.Missed))
    == Error(decision.GaveUp("a day has passed"))
  assert decision.ready(Ok(ports.Held))
    == Error(decision.Later("the address is off or has just failed"))
  assert decision.ready(Error(ports.NotStored("away")))
    == Error(decision.Later("away"))
}

/// The operator reads these with the job.
pub fn each_reason_is_kept_in_words_test() -> Nil {
  list.each(
    [
      #(ports.HostNotListed, "the host is not listed any more"),
      #(ports.OtherStatus(404), "HTTP 404"),
      #(ports.NoAnswer, "no answer in time"),
      #(ports.CertificateRefused, "the certificate was refused"),
      #(ports.NoConnection, "no connection"),
      #(ports.ConnectionBroke, "the connection broke"),
    ],
    fn(one) {
      let reason = decision.send_reason(one.0)
      assert decision.recorded(Ok(Nil), Some(reason)) == decision.Later(one.1)
    },
  )
  assert decision.ready(Error(ports.NoSuchNotice))
    == Error(decision.Later("no such notice"))
  assert decision.ready(Error(ports.UnreadableNotice))
    == Error(decision.Later("a notice that cannot be read"))
}
