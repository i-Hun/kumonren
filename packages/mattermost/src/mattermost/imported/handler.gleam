//// Slice: the link of an account to a person, as another platform had it. An
//// import takes no account from anybody and gives nobody a second one.

/// What is there now. An empty text stands for no link.
pub type Found {
  Found(
    person_of_account: String,
    account_of_person: String,
    imported_before: Bool,
  )
}

pub type Outcome {
  /// The link is made now.
  Linked
  AlreadyLinked
  /// An import made it once, and it is not there any more.
  ImportedBefore
  /// Another person has the account.
  AccountTaken
  /// The person has another account.
  PersonHasAnother
}

pub fn decide(
  account account: String,
  person person: String,
  found found: Found,
) -> Outcome {
  let Found(person_of_account:, account_of_person:, imported_before:) = found
  case person_of_account, account_of_person {
    at, _ if at == person -> AlreadyLinked
    "", "" ->
      case imported_before {
        True -> ImportedBefore
        False -> Linked
      }
    "", other if other != account -> PersonHasAnother
    _, _ -> AccountTaken
  }
}
