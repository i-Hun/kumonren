import mattermost/imported/handler.{Found}

fn decide(
  of_account: String,
  of_person: String,
  before: Bool,
) -> handler.Outcome {
  handler.decide(
    account: "a1",
    person: "ann",
    found: Found(of_account, of_person, before),
  )
}

pub fn a_link_takes_nothing_from_anybody_test() -> Nil {
  assert decide("", "", False) == handler.Linked
  assert decide("ann", "a1", True) == handler.AlreadyLinked
  assert decide("", "", True) == handler.ImportedBefore
  assert decide("bob", "", False) == handler.AccountTaken
  assert decide("", "a2", False) == handler.PersonHasAnother
  assert decide("bob", "a2", True) == handler.AccountTaken
}
