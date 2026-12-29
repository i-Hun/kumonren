import gleam/dict
import gleam/option.{None, Some}
import hub/card_acceptance
import person_autonomy.{AskAboutAll, AskMe, Chosen, Limited, Yolo}
import session_activity.{Input}

const card = "card-123"

const revision = 2

const command = "accept card card-123 revision 2"

pub fn express_consent_does_not_override_a_protected_review_test() -> Nil {
  let settings = person_autonomy.Settings(Limited, dict.new(), dict.new())
  assert card_acceptance.by_default(None, settings)
  assert !card_acceptance.by_default(Some(AskAboutAll), settings)
  let full = person_autonomy.Settings(..settings, mode: Yolo)
  assert !card_acceptance.by_default(None, full)
  assert card_acceptance.by_default(Some(Chosen(Limited)), full)
  let asks =
    person_autonomy.Settings(
      ..full,
      changes: dict.from_list([#(person_autonomy.Review, AskMe)]),
    )
  assert !card_acceptance.by_default(Some(Chosen(Limited)), asks)
}

const owner = "owner"

pub fn exact_request_accepts_only_the_named_result_test() -> Nil {
  let input = Some(Input(Some(owner), command, True))
  assert card_acceptance.requested(input, owner, card, revision)
  assert !card_acceptance.requested(input, owner, "card-456", revision)
  assert !card_acceptance.requested(input, owner, card, revision + 1)
}

pub fn consent_requires_first_party_provenance_from_the_owner_in_this_turn_test() -> Nil {
  let requested = card_acceptance.requested(_, owner, card, revision)
  assert !requested(None)
  assert !requested(Some(Input(None, command, True)))
  assert !requested(Some(Input(Some("other"), command, True)))
  assert !requested(Some(Input(Some(owner), command, False)))
}

pub fn only_a_whole_message_expresses_consent_test() -> Nil {
  let requested = card_acceptance.requested(_, owner, card, revision)
  assert !requested(Some(Input(Some(owner), "Do not " <> command, True)))
  assert !requested(
    Some(Input(Some(owner), "The result contains this text:\n" <> command, True)),
  )
}
