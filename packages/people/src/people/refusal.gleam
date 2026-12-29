//// Why the module refused something, from the words of a slice to the ones of
//// the public entry, which has the same variants and explains them.

import people/ask_provider/handler as ask_provider
import people/disable_person/handler as disable_person
import people/keep_grant/handler as keep_grant
import people/ports
import people/resume_session/handler as resume_session
import people/sign_in_company/handler as sign_in_company

pub type Refusal {
  NotSignedIn
  AttemptRefused
  ProviderRefused(detail: String)
  PersonDisabled
  AwaitingApproval
  UnknownPerson
  LocalUser
  TryAgain(detail: String)
  Failed(detail: String)
}

pub fn provider(error: ports.ProviderError) -> Refusal {
  case error {
    ports.Denied(detail:) | ports.Untrusted(detail:) -> ProviderRefused(detail:)
    ports.Unanswered(detail:) -> TryAgain("provider: " <> detail)
  }
}

pub fn store(error: ports.StoreError) -> Refusal {
  case error {
    ports.StoreUnavailable -> TryAgain("database")
    ports.StoreDefect(detail:) -> Failed(detail:)
  }
}

pub fn sign_in(refusal: sign_in_company.Refusal) -> Refusal {
  case refusal {
    sign_in_company.NotYours -> AttemptRefused
    sign_in_company.Disabled -> PersonDisabled
    sign_in_company.AwaitingApproval -> AwaitingApproval
    sign_in_company.Provider(error) -> provider(error)
    sign_in_company.Store(error) -> store(error)
  }
}

pub fn session(refusal: resume_session.Refusal) -> Refusal {
  case refusal {
    resume_session.NotSignedIn -> NotSignedIn
    resume_session.TryAgain(detail:) -> TryAgain(detail:)
    resume_session.Broken(detail:) -> Failed(detail:)
  }
}

pub fn disable(refusal: disable_person.Refusal) -> Refusal {
  case refusal {
    disable_person.UnknownPerson -> UnknownPerson
    disable_person.LocalUser -> LocalUser
    disable_person.Store(error) -> store(error)
  }
}

pub fn background(refusal: ask_provider.Refusal) -> Refusal {
  case refusal {
    ask_provider.Disabled -> PersonDisabled
    ask_provider.NotSignedIn -> NotSignedIn
    ask_provider.Store(error) -> store(error)
  }
}

pub fn grant(refusal: keep_grant.Refusal) -> Refusal {
  case refusal {
    keep_grant.NotYours | keep_grant.Withdrawn -> AttemptRefused
    keep_grant.UnknownPerson -> UnknownPerson
    keep_grant.Disabled -> PersonDisabled
    keep_grant.Provider(error) -> provider(error)
    keep_grant.Store(error) -> store(error)
  }
}
