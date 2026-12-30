//// Fakes of the ports. Every call is written down, so a test sees also what did
//// not happen.

import gleam/erlang/process.{type Subject}
import gleam/option.{type Option, None}
import gleam/time/timestamp
import people/domain
import people/ports
import people/vault

pub const issuer = "https://login.example"

pub const person =
  domain.Person(
    id: "0123456789abcdef0123456789abcdef",
    issuer: issuer,
    subject: "subject-1",
    name: "Ada",
  )

/// A person as the store reads them.
pub fn known(
  person: domain.Person,
  standing: domain.Standing,
  vouched: Option(Int),
) -> ports.Known {
  ports.Known(
    person:,
    standing:,
    vouched:,
    created_at: timestamp.from_unix_seconds(0),
  )
}

pub type Calls =
  Subject(String)

pub fn calls(subject: Calls) -> List(String) {
  case process.receive(subject, within: 0) {
    Ok(call) -> [call, ..calls(subject)]
    Error(Nil) -> []
  }
}

/// Everything works and there is nobody yet.
pub fn store(calls: Calls) -> ports.Store {
  ports.Store(
    use_attempt: fn(_) { done(calls, "use_attempt", ports.FirstReturn) },
    forget_expired_sessions: fn() { Ok(Nil) },
    start_session: fn(new, _) {
      let ports.NewPerson(id:, issuer:, subject:, name:, ..) = new
      done(
        calls,
        "start_session",
        ports.Started(domain.Person(id:, issuer:, subject:, name:)),
      )
    },
    read_session: fn(_) { done(calls, "read_session", None) },
    ask_provider: fn(_) { done(calls, "ask_provider", ports.ThisRequest) },
    stop_asking: fn(_) { done(calls, "stop_asking", Nil) },
    confirm: fn(_, _, _) { done(calls, "confirm", ports.Kept) },
    refuse: fn(_) { done(calls, "refuse", Nil) },
    seen: fn(_) { done(calls, "seen", Nil) },
    end_session: fn(_) { done(calls, "end_session", Nil) },
    sign_out: fn(_) { done(calls, "sign_out", Nil) },
    set_account: fn(_, _, _) {
      done(calls, "set_account", ports.AccountChanged)
    },
    read_person: fn(_) { done(calls, "read_person", None) },
    list_people: fn() { done(calls, "list_people", []) },
    grants: grants(calls),
  )
}

/// Nobody gave a grant yet.
pub fn grants(calls: Calls) -> ports.Grants {
  ports.Grants(
    read: fn(_) { done(calls, "read_grant", ports.Absent) },
    take_turn: fn(_, _) { done(calls, "take_turn", ports.Busy) },
    renew: fn(_, _) { done(calls, "renew_grant", Nil) },
    refuse: fn(_, _) { done(calls, "refuse_grant", Nil) },
    silent: fn(_) { done(calls, "silent", Nil) },
    lose: fn(_, _) { done(calls, "lose_grant", Nil) },
    give: fn(_, _) { done(calls, "give_grant", ports.GrantKept) },
    withdraw: fn(_) { done(calls, "withdraw_grant", ports.GrantWithdrawn) },
    allow: fn(_) { done(calls, "allow_grant", Nil) },
  )
}

fn done(calls: Calls, name: String, value: a) -> Result(a, ports.StoreError) {
  process.send(calls, name)
  Ok(value)
}

pub fn provider(
  calls: Calls,
  answer: Result(ports.Confirmed, ports.ProviderError),
) -> ports.Provider {
  ports.Provider(
    issuer:,
    fresh_seconds: domain.fresh_limit,
    vault: vault.vault("the secret of the hub"),
    sign_in_url: fn(_) { Ok(issuer <> "/authorize") },
    grant_url: fn(_, _) { Ok(issuer <> "/authorize") },
    exchange: fn(code, _) {
      process.send(calls, "exchange " <> code)
      answer
    },
    refresh: fn(token, subject) {
      process.send(calls, "refresh " <> token <> " of " <> subject)
      answer
    },
  )
}

pub fn confirmed(refresh_token: Option(String)) -> ports.Confirmed {
  ports.Confirmed(
    subject: person.subject,
    name: "Ada",
    verified_email: None,
    refresh_token:,
  )
}
