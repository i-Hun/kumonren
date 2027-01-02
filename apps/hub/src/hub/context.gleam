//// What the routes need, and how the hub connects its modules for it.

import airflow
import audit
import ffi
import gleam/erlang/process
import gleam/list
import gleam/option.{type Option, None, Some}
import history
import hub/autonomy.{type Autonomy}
import hub/browser_setup
import hub/claimed_meter
import hub/clock
import hub/company
import hub/config.{type Config}
import hub/directory_word
import hub/gateway.{type Gateway}
import hub/key_owner
import hub/keyed_get
import hub/launcher_setting
import hub/mattermost/chat
import hub/mattermost/settings as mattermost_settings
import hub/mattermost/teams_bot
import hub/mcp/settings as mcp_settings
import hub/media
import hub/memory_setting
import hub/message_intake
import hub/model_intake
import hub/model_meter
import hub/model_profile.{type ModelProfile}
import hub/model_setting
import hub/observe
import hub/reports
import hub/setup/service as setup_service
import hub/skill_source
import hub/split_delivery
import hub/stored_providers
import hub/turn_events/watcher
import hub/turn_signals
import hub/web_ui
import hub/webhook/report
import identity
import mattermost
import mattermost_rooms
import mcp_calls
import mcp_hub
import memory
import model_providers
import models
import objects
import people
import people_background as away
import pog
import read_log
import rights
import sessions
import storage
import tasks
import turn_progress
import usage
import webhooks

/// The one budget of the single local user.
pub const account = "local"

pub const period = "all"

pub const mcp_timeout_ms = 120_000

/// The message route: session id, request key, text, name of person's sandbox.
pub type AcceptMessage =
  fn(String, String, String, String) ->
    Result(sessions.Receipt, sessions.Refusal)

/// A message that chooses its model or a named agent.
pub type AcceptWithChoice =
  fn(String, String, String, String, message_intake.Choice) ->
    Result(sessions.Receipt, sessions.Refusal)

pub type Sandbox {
  /// A person's sandbox name and a key that opens only that sandbox.
  Sandbox(
    url: String,
    name_of: fn(String) -> String,
    key: fn(String) -> String,
    offered: launcher_setting.Offered,
  )
}

/// A chat bot; `api.surface` says of which chat.
pub type Mattermost {
  Mattermost(store: mattermost.Store, api: mattermost.Api)
}

/// The tools behind the gateway to MCP servers.
pub type McpTools {
  McpTools(
    catalog: mcp_hub.Catalog,
    keys: mcp_hub.Keys,
    gateway: mcp_calls.Gateway,
    timeout_ms: Int,
    callback: Option(String),
    authorities: ffi.Authorities,
    refuse_new_addresses: Bool,
  )
}

/// A conversation: session id, name and team scope, none for a personal one.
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
    /// Current owner, team and permissions; unowned sessions are local.
    right: fn(String) -> Result(rights.SessionRight, rights.Refusal),
    /// Person and scope: may they work there now.
    may_use: fn(String, String) -> Result(Nil, rights.Refusal),
    /// Every scope where the person may work now.
    scopes: fn(String) -> Result(List(String), rights.Refusal),
    of_person: fn(String) -> Result(List(Owned), storage.Failure),
    of_all: fn() -> Result(List(#(String, Owned)), storage.Failure),
    /// Adds the entry of a change to the action log, in its transaction.
    record_change: fn(pog.Connection, audit.Action) ->
      Result(Nil, storage.Failure),
  )
}

/// One value for all routes. Tests replace single fields with fakes.
pub type Context {
  Context(
    access_token: String,
    people: people.Store,
    /// Company sign-in provider, absent for the single local user.
    company: Option(people.Provider),
    /// Whom the provider of the environment lets in without an approval.
    door: people.Door,
    /// From the environment. `hub/stored_directory` says what holds now.
    scim: Option(company.Scim),
    /// Segments of the address where the provider sends the browser back.
    callback_path: List(String),
    conversations: Conversations,
    /// Adds an entry to the action log that describes no change of its own.
    record: fn(audit.Action) -> Result(Nil, storage.Failure),
    refused_before: fn(String, String, String) -> Result(Bool, storage.Failure),
    /// May absent people continue? Like `may_start`, ask outside a transaction.
    is_active: fn(String) -> Result(Bool, people.Refusal),
    /// May new work start for a person who is not here.
    may_start: fn(String) -> Result(people.Start, people.Refusal),
    engine_token: String,
    launcher_token: Option(String),
    keyed_get: keyed_get.Client,
    review_vault: Option(mcp_hub.Vault),
    accept_message: AcceptMessage,
    accept_with_choice: AcceptWithChoice,
    turns: sessions.TurnStore,
    database: pog.Connection,
    installation: setup_service.Dependencies,
    bucket: objects.Bucket,
    history: history.HistoryStore,
    /// What a model request may hold: its messages and its tools.
    input_tokens: Int,
    journal: audit.Journal,
    /// The process that wakes the open event streams.
    watcher: process.Name(watcher.Message),
    signals: process.Name(turn_signals.Message),
    tasks: tasks.Store,
    /// The same boards for changes that go into the action log, as whose.
    board_store: fn(audit.Actor) -> tasks.Store,
    documents: mcp_hub.DocumentStore,
    meter: fn(identity.Grant, models.Route) -> models.Meter,
    answers: models.Answers,
    /// Without an adapter no model call reserves or sends anything.
    provider: Option(models.Provider),
    additional_models: List(model_setting.Model),
    /// Those that an administrator keeps; `hub/web_providers` adds their models.
    kept_providers: fn() ->
      Result(List(model_providers.Stored), storage.Failure),
    model: String,
    /// Sent to the engine with a claim. No token holds it.
    model_profile: ModelProfile,
    route: models.Route,
    /// Reserve room for executor answers at the lead's prices.
    answer_route: models.Route,
    turn_limit_micro: Int,
    turn_request_limit: Int,
    /// How often and how long a refused model request may be sent again.
    retry: models.Policy,
    quota: String,
    /// The clock and the pause of the attempts between sends.
    timer: models.Timer,
    turn_key: identity.SigningKey,
    clock: identity.Clock,
    turn_seconds: Int,
    /// The lease of a claim, and of each renewal.
    claim_seconds: Int,
    stalls: turn_progress.Policy,
    /// Names of the documents that a turn compares.
    reports: List(String),
    sandbox: Option(Sandbox),
    web_ui: Option(web_ui.Ui),
    browser: Option(browser_setup.Browser),
    /// What turns cost, asked once for all. One without requests is left out.
    turn_costs: fn(List(String)) ->
      Result(List(#(String, usage.TurnCost)), storage.Failure),
    /// What a person is asked about before a call goes out.
    autonomy: Autonomy,
    /// The receiver of `send`; without it the tool is not offered.
    send: Option(Gateway),
    mcp: Option(McpTools),
    /// Where skills can be imported from.
    skill_sources: skill_source.Sources,
    /// MCP servers of the hub itself, which work in Airflow.
    airflow: airflow.Servers,
    /// Without one `recall` gives the newest records and nothing is indexed.
    memory_engine: Option(memory.Engine),
    /// What is not set up there is not offered.
    media: media.Media,
    /// How long a question to a person stays open.
    approval_seconds: Int,
    /// The other surfaces of the personal agent, one of a kind.
    chats: List(Mattermost),
    /// The channels of Mattermost, which the hub polls for new posts.
    rooms: Option(mattermost_rooms.Rooms),
    /// The channels or groups of the chats that deliver events to the hub.
    pushed_rooms: List(mattermost_rooms.Push),
    /// Of the chats that call the hub, each only with its bot.
    whatsapp: Option(mattermost_settings.Webhook),
    teams: Option(teams_bot.Intake),
    presses: Option(chat.Presses),
    /// Without it no program hears of its turns.
    webhooks: Option(webhooks.Settings),
    event_secret: Option(String),
    account: String,
    period: String,
    /// Names this start of the hub, see `record.refused`.
    instance: String,
    /// Counts errors of the model for the operator.
    model_failed: fn(observe.ModelError, Int) -> Nil,
  )
}

/// Connects the modules to database and settings; sends and writes nothing.
pub fn build(
  database: pog.Connection,
  config: Config,
  provider: Option(models.Provider),
) -> Context {
  let turns =
    split_delivery.turns(database, config.turns_per_person, config.webhooks)
  let board_store = case config.webhooks {
    Some(_) -> tasks.postgres_telling(database, _, tell: report.card)
    None -> tasks.postgres_recorded(database, _)
  }
  let store = people.postgres(database)
  let oidc =
    directory_word.provider(database, config.company)
    |> option.map(stored_providers.beside(_, database, config.setting))
  let operator = config.model
  let available = model_setting.names(operator, config.additional_models)
  let accept = model_intake.accepting(database, operator, available)
  Context(
    access_token: config.access_token,
    people: store,
    company: oidc,
    door: company.door(config.company),
    scim: company.scim(config.company),
    callback_path: company.callback_path(config.company),
    conversations: conversations(database),
    record: audit.record_action(database, _),
    refused_before: fn(name, target, instance) {
      read_log.refused(database, name, target, [#("hub", instance)])
    },
    is_active: key_owner.or_service(away.may_go_on(store, oidc, _), True),
    may_start: key_owner.or_service(
      away.may_start(store, oidc, _),
      service: people.MayStart,
    ),
    engine_token: config.engine_token,
    launcher_token: option.map(config.launcher, fn(launcher) { launcher.token }),
    keyed_get: config.keyed_get,
    review_vault: option.map(config.mcp, fn(settings) { settings.vault }),
    accept_message: fn(id, key, text, sandbox) {
      accept(id, key, text, sandbox, model_intake.unchosen)
    },
    accept_with_choice: accept,
    turns:,
    database:,
    installation: setup_service.live(config.setting),
    bucket: config.bucket,
    history: history.postgres(database),
    input_tokens: config.input_tokens,
    journal: audit.postgres(database),
    watcher: process.new_name("turn_watcher"),
    instance: turn_signals.generation(),
    signals: process.new_name("turn_signals"),
    tasks: tasks.postgres(database),
    board_store:,
    documents: mcp_hub.postgres(database),
    meter: fn(grant, route) { model_meter.claimed(database, grant, route) },
    answers: models.postgres(database),
    provider:,
    additional_models: config.additional_models,
    kept_providers: fn() { model_providers.all(database) },
    model: config.model,
    model_profile: config.model_profile,
    route: config.route,
    answer_route: config.route,
    turn_limit_micro: config.turn_limit_micro,
    turn_request_limit: config.turn_request_limit,
    retry: config.retry,
    quota: config.quota,
    timer: models.timer(),
    turn_key: config.turn_key,
    clock: identity.clock(now: clock.unix_seconds),
    turn_seconds: config.turn_seconds,
    claim_seconds: config.claim_seconds,
    stalls: config.stalls,
    reports: list.map(config.report_files, reports.name),
    web_ui: config.web_ui,
    sandbox: option.map(config.launcher, fn(launcher) {
      Sandbox(
        url: launcher.url,
        name_of: fn(person_id) { person_id },
        key: identity.sandbox_key(secret: launcher.token, name: _),
        offered: launcher.offered,
      )
    }),
    browser: browser_setup.of(config),
    turn_costs: usage.turn_costs(database, _),
    autonomy: config.autonomy,
    send: option.map(config.send_url, gateway.http),
    mcp: option.map(config.mcp, fn(settings) {
      McpTools(
        catalog: autonomy.catalog(database, config.autonomy),
        keys: mcp_hub.keys(database, settings.vault, mcp_hub.ask_provider)
          |> mcp_hub.trusting(settings.authorities),
        gateway: mcp_settings.gateway(settings, mcp_timeout_ms),
        timeout_ms: mcp_timeout_ms,
        callback: settings.callback,
        authorities: settings.authorities,
        refuse_new_addresses: settings.refuse_new_addresses,
      )
    }),
    airflow: config.airflow,
    memory_engine: option.map(config.memory, memory_setting.engine(_, database)),
    media: config.media,
    approval_seconds: config.approval_seconds,
    skill_sources: skill_source.sources(config.skill_hosts),
    chats: list.map(config.chats, fn(settings) {
      let api = chat.api(database, settings)
      Mattermost(mattermost.postgres(database, api.surface), api)
    }),
    rooms: chat.rooms(config.chats),
    pushed_rooms: chat.pushed_rooms(config.chats),
    whatsapp: chat.webhook(config.chats),
    teams: teams_bot.intake(database, config.chats),
    presses: chat.presses(database, config.chats),
    webhooks: config.webhooks,
    event_secret: config.event_secret,
    account:,
    period:,
    model_failed: fn(_, _) { Nil },
  )
}

fn conversations(database: pog.Connection) -> Conversations {
  let store = rights.postgres(database)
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
    right: claimed_meter.session_right(store, _),
    may_use: fn(person, scope) {
      rights.check(store, person:, action: rights.Use, scope:)
    },
    scopes: fn(person) { rights.scopes(store, person:, action: rights.Use) },
    of_person: rights.sessions_of_person(database, _),
    of_all: fn() { rights.sessions_of_all(database) },
    record_change: audit.record_action,
  )
}
