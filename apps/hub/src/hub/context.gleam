//// What the routes need, and how the hub connects its modules for it.

import audit
import gleam/bit_array
import gleam/crypto
import gleam/list
import gleam/option.{type Option}
import gleam/result
import gleam/string
import gleam/time/timestamp
import history
import hub/company
import hub/config.{type Config}
import hub/gateway.{type Gateway}
import hub/mattermost/settings as mattermost_settings
import hub/model_profile.{type ModelProfile}
import hub/model_record
import hub/person_answers
import hub/reports
import hub/web_ui
import identity
import mattermost
import mcp_calls
import mcp_hub
import models
import people
import pog
import rights
import sessions
import storage
import tasks
import usage

/// The one budget of the single local user.
pub const account = "local"

pub const period = "all"

/// The longest that a model waits for a tool of an MCP server.
const mcp_timeout_ms = 120_000

/// The use case behind the message route: session id, request key, text and the
/// name of the sandbox of the person.
pub type AcceptMessage =
  fn(String, String, String, String) ->
    Result(sessions.Receipt, sessions.Refusal)

/// The same for a message that names its agent. The last function writes that
/// down in the transaction of the message, before its turn opens.
pub type AcceptForAgent =
  fn(
    String,
    String,
    String,
    String,
    fn(pog.Connection) -> Result(Nil, sessions.Refusal),
  ) -> Result(sessions.Receipt, sessions.Refusal)

/// The launcher of the sandboxes, one for each person.
pub type Sandbox {
  /// `name_of` gives the name of the sandbox of a person, `key` the key that
  /// opens the sandbox of this name and no other.
  Sandbox(url: String, name_of: fn(String) -> String, key: fn(String) -> String)
}

/// The bot of the company's Mattermost and what the hub keeps about it.
pub type Mattermost {
  Mattermost(store: mattermost.Store, api: mattermost.Api)
}

/// The tools behind the gateway to MCP servers.
pub type McpTools {
  McpTools(
    catalog: mcp_hub.Catalog,
    keys: mcp_hub.Keys,
    gateway: mcp_calls.Gateway,
  )
}

/// A conversation of a person: the id of its session, its name and the scope of
/// its team, none for a personal one.
pub type Owned =
  #(String, String, Option(String))

/// Whose conversation is whose: the functions of `rights` for sessions.
pub type Conversations {
  Conversations(
    /// Person, name and the id of a new session.
    open: fn(String, String, String) -> Result(String, rights.Refusal),
    /// Person and name.
    find: fn(String, String) -> Result(String, rights.Refusal),
    owner: fn(String) -> Result(String, rights.Refusal),
    /// Person, team, name and the id of a new session.
    open_team: fn(String, String, String, String) ->
      Result(String, rights.Refusal),
    /// Person, team and name.
    find_team: fn(String, String, String) -> Result(String, rights.Refusal),
    /// The scope of the team of a session, none for a personal one.
    team: fn(String) -> Result(Option(String), rights.Refusal),
    /// Person and scope: may they work there now.
    may_use: fn(String, String) -> Result(Nil, rights.Refusal),
    /// Every scope where the person may work now.
    scopes: fn(String) -> Result(List(String), rights.Refusal),
    of_person: fn(String) -> Result(List(Owned), storage.Failure),
    /// Everybody's, each with its person.
    of_all: fn() -> Result(List(#(String, Owned)), storage.Failure),
    /// Adds the entry of a change to the action log, in its transaction.
    record_change: fn(pog.Connection, audit.Action) ->
      Result(Nil, storage.Failure),
  )
}

pub type Context {
  Context(
    access_token: String,
    people: people.Store,
    /// The provider of the company, or none for one local user.
    company: Option(people.Provider),
    /// Segments of the address where the provider sends the browser back.
    callback_path: List(String),
    conversations: Conversations,
    /// Adds an entry to the action log that describes no change of its own.
    record: fn(audit.Action) -> Result(Nil, storage.Failure),
    /// May work go on for a person who is not here. This and `may_start` can ask
    /// the provider: never inside a transaction.
    is_active: fn(String) -> Result(Bool, people.Refusal),
    /// May new work start for a person who is not here.
    may_start: fn(String) -> Result(people.Start, people.Refusal),
    engine_token: String,
    /// Authority for launcher callbacks only, never included in engine grants.
    launcher_token: Option(String),
    accept_message: AcceptMessage,
    accept_for_agent: AcceptForAgent,
    turns: sessions.TurnStore,
    /// For a write of two modules in one transaction.
    db: pog.Connection,
    history: history.HistoryStore,
    /// What a model request may hold: its messages and its tools.
    input_tokens: Int,
    /// The journal of a turn, read by number.
    journal: audit.Journal,
    /// The boards of tasks.
    tasks: tasks.Store,
    /// The same boards for changes that go into the action log, as whose.
    board_store: fn(audit.Actor) -> tasks.Store,
    documents: mcp_hub.DocumentStore,
    meter: fn(identity.Grant) -> models.Meter,
    answers: models.Answers,
    /// Without an adapter no model call reserves or sends anything.
    provider: Option(models.Provider),
    model: String,
    /// Sent to the engine with a claim. No token holds it.
    model_profile: ModelProfile,
    route: models.Route,
    turn_limit_micro: Int,
    turn_request_limit: Int,
    /// How often and how long a refused model request may be sent again.
    retry: models.Policy,
    /// The clock and the pause of the attempts between sends.
    timer: models.Timer,
    turn_key: identity.SigningKey,
    clock: identity.Clock,
    turn_seconds: Int,
    /// The lease of a claim, and of each renewal.
    claim_seconds: Int,
    /// Names of the documents that a turn compares.
    reports: List(String),
    sandbox: Option(Sandbox),
    web_ui: Option(web_ui.Ui),
    turn_cost: fn(String) -> Result(usage.TurnCost, storage.Failure),
    /// The receiver of `send`; without it the tool is not offered.
    send: Option(Gateway),
    /// Without MCP servers their tools are not offered.
    mcp: Option(McpTools),
    /// How long a question to a person stays open.
    approval_seconds: Int,
    /// The second surface of the personal agent, if it is configured.
    mattermost: Option(Mattermost),
    /// The budget that all turns are paid from.
    account: String,
    period: String,
  )
}

pub fn build(
  db: pog.Connection,
  config: Config,
  provider: Option(models.Provider),
) -> Context {
  let turns = sessions.postgres_turns(db)
  let person_store = people.postgres(db)
  let provider_of_company = option.map(config.company, people.provider)
  let background = people.background(person_store, provider_of_company)
  Context(
    access_token: config.access_token,
    people: person_store,
    company: provider_of_company,
    callback_path: company.callback_path(config.company),
    conversations: conversations(db),
    record: audit.record_action(db, _),
    is_active: background.may_go_on,
    may_start: background.may_start,
    engine_token: config.engine_token,
    launcher_token: option.map(config.launcher, fn(launcher) { launcher.token }),
    accept_message: fn(session_id, request_key, text, sandbox_name) {
      use _ <- accept_and_open(db, session_id, request_key, text, sandbox_name)
      Ok(Nil)
    },
    accept_for_agent: fn(session_id, request_key, text, sandbox_name, choose) {
      accept_and_open(db, session_id, request_key, text, sandbox_name, choose)
    },
    turns:,
    db:,
    history: history.postgres(db),
    input_tokens: config.input_tokens,
    journal: audit.postgres(db),
    tasks: tasks.postgres(db),
    board_store: tasks.postgres_recorded(db, _),
    documents: mcp_hub.postgres(db),
    meter: claimed_meter(db, _),
    answers: models.postgres(db),
    provider:,
    model: config.model,
    model_profile: config.model_profile,
    route: config.route,
    turn_limit_micro: config.turn_limit_micro,
    turn_request_limit: config.turn_request_limit,
    retry: config.retry,
    timer: models.timer(),
    turn_key: config.turn_key,
    clock: identity.clock(now: unix_seconds),
    turn_seconds: config.turn_seconds,
    claim_seconds: config.claim_seconds,
    reports: list.map(config.report_files, reports.name),
    web_ui: config.web_ui,
    sandbox: option.map(config.launcher, fn(launcher) {
      Sandbox(
        url: launcher.url,
        name_of: fn(person_id) { person_id },
        key: identity.sandbox_key(secret: launcher.token, name: _),
      )
    }),
    turn_cost: fn(turn_id) { usage.turn_cost(db, turn_id:) },
    send: option.map(config.send_url, gateway.http),
    mcp: option.map(config.mcp, fn(settings) {
      McpTools(
        catalog: mcp_hub.catalog(db),
        keys: mcp_hub.keys(db, settings.vault),
        gateway: mcp_calls.gateway(
          url: settings.gateway_url <> "/mcp",
          timeout_ms: mcp_timeout_ms,
        ),
      )
    }),
    approval_seconds: config.approval_seconds,
    mattermost: option.map(config.mattermost, fn(settings) {
      let mattermost_settings.Settings(url:, token:) = settings
      Mattermost(mattermost.postgres(db), mattermost.http(url, token))
    }),
    account:,
    period:,
  )
}

fn conversations(db: pog.Connection) -> Conversations {
  let store = rights.postgres(db)
  Conversations(
    open: fn(person, name, new_id) {
      rights.open_session(store, person:, name:, new_id:)
    },
    find: fn(person, name) { rights.find_session(store, person:, name:) },
    owner: fn(session_id) { rights.session_owner(store, session_id:) },
    open_team: fn(person, team, name, new_id) {
      rights.open_team_session(store, person:, team:, name:, new_id:)
    },
    find_team: fn(person, team, name) {
      rights.find_team_session(store, person:, team:, name:)
    },
    team: fn(session_id) { rights.session_team(store, session_id:) },
    may_use: fn(person, scope) {
      rights.check(store, person:, action: rights.Use, scope:)
    },
    scopes: fn(person) { rights.scopes(store, person:, action: rights.Use) },
    of_person: rights.sessions_of_person(db, _),
    of_all: fn() { rights.sessions_of_all(db) },
    record_change: audit.record_action,
  )
}

fn claimed_meter(db: pog.Connection, grant: identity.Grant) -> models.Meter {
  let lock = fn(tx) { lock_for_model(tx, grant) }
  models.guarded_meter(
    db,
    lock,
    model_record.admitted(_, grant),
    model_record.refused(db, grant, _),
  )
}

fn lock_for_model(
  tx: pog.Connection,
  grant: identity.Grant,
) -> Result(List(String), models.MeterError) {
  case sessions.lock_claim(tx, grant.turn_id, grant.claim_number) {
    Ok(_) -> payers(tx, grant.session_id)
    Error(refusal) ->
      Error(case refusal {
        sessions.ClaimLost -> models.admission_denied("claim_lost")
        sessions.TurnStopped -> models.admission_denied("turn_stopped")
        sessions.TurnFinished -> models.admission_denied("turn_finished")
        sessions.TryAgain -> models.meter_unavailable
        sessions.InvalidSessionId
        | sessions.InvalidRequestKey
        | sessions.InvalidTurnId
        | sessions.InvalidClaimKey
        | sessions.InvalidCode
        | sessions.InvalidSandboxName
        | sessions.InvalidClaimNumber
        | sessions.InvalidLease
        | sessions.InvalidSequence
        | sessions.EmptyText
        | sessions.EmptyAnswer
        | sessions.NullCharacter
        | sessions.TextTooLong(_)
        | sessions.RequestKeyReused
        | sessions.TurnIdReused
        | sessions.UnknownMessage
        | sessions.UnknownTurn
        | sessions.UnknownSession
        | sessions.NotClaimed
        | sessions.StopNotRequested
        | sessions.ClaimFinished
        | sessions.StoreDefect(_) ->
          models.meter_refused(string.inspect(refusal))
      })
  }
}

/// The accounts that a request of this session counts for: its owner and each
/// of their teams at this moment. A session without an owner is the local
/// user's, as in `hub/access`.
pub fn payers(
  tx: pog.Connection,
  session_id: String,
) -> Result(List(String), models.MeterError) {
  let store = rights.in_transaction(tx)
  let found = {
    use person <- result.try(
      rights.session_owner(store, session_id:) |> person_answers.or_local,
    )
    use scopes <- result.map(rights.scopes(store, person:, action: rights.Use))
    ["person/" <> person, ..list.filter(scopes, string.starts_with(_, "team/"))]
  }
  result.map_error(found, model_record.unknown_rights)
}

/// Writes the configured limit of the budget.
pub fn set_budget(
  db: pog.Connection,
  config: Config,
) -> Result(Nil, usage.Refusal) {
  usage.set_budget(
    usage.postgres(db),
    account:,
    period:,
    limit_micro: config.budget_micro,
  )
}

/// Commit receipt and scheduling together. A correction already has a target.
/// `choose` runs only for a new message.
fn accept_and_open(
  db: pog.Connection,
  session_id: String,
  request_key: String,
  text: String,
  sandbox_name: String,
  choose: fn(pog.Connection) -> Result(Nil, sessions.Refusal),
) -> Result(sessions.Receipt, sessions.Refusal) {
  use tx <- storage.transaction(db, fn(failure) {
    case failure {
      storage.Unavailable -> sessions.TryAgain
      storage.Constraint(name) -> sessions.StoreDefect(name)
      storage.Defect(detail) -> sessions.StoreDefect(detail)
    }
  })
  let #(messages, turns) = sessions.in_transaction(tx)
  use receipt <- result.try(sessions.accept_message(
    messages,
    session_id:,
    request_key:,
    text:,
    sandbox_name:,
  ))
  use _ <- result.try(case receipt {
    sessions.Accepted(..) -> choose(tx)
    sessions.Replayed(..) -> Ok(Nil)
  })
  sessions.open_turn(
    turns,
    turn_id: new_turn_id(),
    session_id:,
    message_sequence: receipt.sequence,
  )
  |> result.replace(receipt)
}

fn new_turn_id() -> String {
  crypto.strong_random_bytes(16)
  |> bit_array.base16_encode
  |> string.lowercase
}

fn unix_seconds() -> Int {
  let #(seconds, _) =
    timestamp.system_time() |> timestamp.to_unix_seconds_and_nanoseconds
  seconds
}
