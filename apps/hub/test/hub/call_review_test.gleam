import gleam/dict.{type Dict}
import gleam/option.{type Option, None, Some}
import hub/call_review
import hub/person_calls
import person_autonomy

pub fn inherited_normal_default_does_not_override_named_automation_test() -> Nil {
  assert !call_review.human_policy(
    person_autonomy.Unlimited,
    normal(dict.new(), None),
    "send",
    Some(person_autonomy.Send),
  )
}

pub fn a_persons_choice_cannot_be_answered_by_automation_test() -> Nil {
  let changes =
    dict.from_list([#(person_autonomy.Final, person_autonomy.AskMe)])
  assert call_review.human_policy(
    person_autonomy.Unlimited,
    normal(changes, None),
    "warehouse/publish",
    Some(person_autonomy.Final),
  )
}

pub fn scoped_ask_and_installation_ceiling_hold_test() -> Nil {
  let aspect = Some(person_autonomy.Undo)
  assert call_review.human_policy(
    person_autonomy.Unlimited,
    normal(dict.new(), Some(person_autonomy.AskAboutAll)),
    "warehouse/change",
    aspect,
  )
  assert call_review.human_policy(
    person_autonomy.ReadOnly,
    person_calls.ByLevel(asks_critical: False),
    "warehouse/change",
    aspect,
  )
}

fn normal(
  changes: Dict(person_autonomy.Aspect, person_autonomy.Value),
  scope: Option(person_autonomy.ConversationMode),
) -> person_calls.Governed {
  let settings =
    person_autonomy.Settings(person_autonomy.Limited, changes, dict.new())
  person_calls.ByPerson(
    person_autonomy.resolve(person_autonomy.Unlimited, settings, scope),
    None,
  )
}
