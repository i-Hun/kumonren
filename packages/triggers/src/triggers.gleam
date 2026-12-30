//// Timed and event-driven work. The hub sends the messages.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import pog
import storage
import triggers/calendar/postgres as clock
import triggers/create/handler as creating
import triggers/create/postgres as create_postgres
import triggers/distribution
import triggers/domain
import triggers/fire/handler as firing
import triggers/fire/postgres as fire_postgres
import triggers/ids
import triggers/manage/postgres as manage
import triggers/manage/resume as resuming
import triggers/runs/postgres as runs

pub const prompt_limit = domain.prompt_limit

pub const script_limit = domain.script_limit

pub const per_person = domain.per_person

pub type Plan =
  domain.Plan

pub const once = domain.Once

pub const cron = domain.Cron

pub const event = domain.Event

pub type Only =
  domain.Only

pub const only = domain.Only

/// Where the result of a run goes besides its conversation: nowhere (`kept`),
/// to the chat of the person, or there unless there is nothing to report.
pub type Report =
  domain.Report

pub const kept = domain.Kept

pub const chat = domain.Chat

pub const chat_if_news = domain.ChatIfNews

pub const report_name = domain.report_name

pub const report_named = domain.report_named

pub type Reported =
  runs.Reported

/// What became of the message of a run to the chat.
pub type Delivery {
  /// Not there yet; `note` says why when a send did not work.
  Pending(note: String)
  Delivered
  /// The agent had nothing to report.
  Silent
  /// It will not get there, for a fixed code.
  Failed(note: String)
}

pub type Check =
  domain.Check

pub const standard = domain.Standard

pub const signed = domain.Signed

pub const token = domain.Token

pub type Draft =
  domain.Draft

pub const draft = domain.Draft

pub type Invalid =
  domain.Invalid

pub const invalid_name = domain.InvalidName

pub const invalid_prompt = domain.InvalidPrompt

pub const invalid_expression = domain.InvalidExpression

pub const unknown_zone = domain.UnknownZone

pub const never_starts = domain.NeverStarts

pub const invalid_filter = domain.InvalidFilter

/// The code of what is wrong with a draft.
pub fn code(invalid: Invalid) -> String {
  domain.invalid_code(invalid)
}

pub type DistributionRefusal =
  distribution.Refusal

pub const check_distribution_cron = distribution.check

pub const stage_distribution_cron = distribution.stage

pub const distribution_capacity = distribution.capacity

pub const keep_distribution_cron = distribution.kept

pub const distribution_message = distribution.message

pub type Trigger =
  manage.Stored

pub type Waiting =
  runs.Waiting

/// How a run ended.
pub type Outcome {
  Sent(conversation: String)
  /// A fixed code.
  Refused(note: String)
}

pub type Run {
  /// None while it waits to be sent. `delivery` is none when the result stays
  /// in its conversation.
  Run(planned_at: Int, outcome: Option(Outcome), delivery: Option(Delivery))
}

/// The expression and the zone of a plan that comes again; none of a single time.
pub const expression = domain.expression

/// How the events of a plan are checked, and in which header; none of a time.
pub const checked_by = domain.checked_by

/// The field and the values that a plan of events is narrowed to, if it is.
pub const narrowed_to = domain.narrowed_to

/// Why no trigger was made.
pub type NotCreated {
  Invalid(Invalid)
  /// The person has `per_person` that can still start.
  TooMany
  NotStored(storage.Failure)
}

/// Why a trigger did not go on.
pub type NotResumed {
  Unknown
  /// The caller did not confirm the current definition of a managed trigger.
  DefinitionChanged
  /// The expression or the zone gives no time any more.
  NothingToStart
  NotWritten(storage.Failure)
}

/// Makes a trigger and returns its id. `now` is in seconds since 1970.
pub fn create(
  database: pog.Connection,
  person_id person_id: String,
  draft draft: Draft,
  now now: Int,
) -> Result(String, NotCreated) {
  let id = ids.new()
  create_as(database, id:, person_id:, draft:, now:) |> result.replace(id)
}

/// Makes a trigger with the caller's id. False when that id was already used.
pub fn create_as(
  database: pog.Connection,
  id id: String,
  person_id person_id: String,
  draft draft: Draft,
  now now: Int,
) -> Result(Bool, NotCreated) {
  use transaction <- storage.transaction(database, on_failure: NotStored)
  creating.handle(
    create_postgres.store(transaction),
    clock.calendar(transaction),
    id:,
    person_id:,
    draft:,
    now:,
  )
  |> result.map_error(not_created)
}

/// What `create` would say about the draft, without making anything.
pub fn check(
  database: pog.Connection,
  draft: Draft,
  now now: Int,
) -> Result(Nil, NotCreated) {
  creating.planned(clock.calendar(database), draft, now:)
  |> result.replace(Nil)
  |> result.map_error(not_created)
}

fn not_created(reason: creating.NotCreated(storage.Failure)) -> NotCreated {
  case reason {
    creating.Invalid(invalid) -> Invalid(invalid)
    creating.TooMany -> TooMany
    creating.NotStored(failure) -> NotStored(failure)
  }
}

/// The triggers of a person, the newest first.
pub const of_person = manage.of_person

/// A person's triggers of this exact team, the newest first.
pub const of_team = manage.of_team

/// False when the person has no such trigger. A repeat changes nothing.
pub fn remove(
  database: pog.Connection,
  person_id person_id: String,
  id id: String,
) -> Result(Bool, storage.Failure) {
  manage.remove(database, person_id, id)
}

/// True when removed, false when already removed, none when never found.
pub const remove_changed = manage.remove_changed

/// Also drops the runs that were not sent yet.
pub fn pause(
  database: pog.Connection,
  person_id person_id: String,
  id id: String,
) -> Result(Bool, storage.Failure) {
  manage.pause(database, person_id, id)
}

/// Pause if the run is still waiting and keep its refusal reason.
pub const pause_after_refusal = manage.pause_after_refusal

/// Goes on from the first time after `now` for an unmanaged trigger. A single
/// time that passed while it was paused starts now.
pub fn resume(
  database: pog.Connection,
  person_id person_id: String,
  id id: String,
  now now: Int,
) -> Result(Nil, NotResumed) {
  resume_definition(database, person_id:, id:, definition_version: None, now:)
}

/// As `resume`, also allowing a managed trigger when its shown definition is
/// still current.
pub fn resume_definition(
  database: pog.Connection,
  person_id person_id: String,
  id id: String,
  definition_version shown: Option(Int),
  now now: Int,
) -> Result(Nil, NotResumed) {
  use transaction <- storage.transaction(database, on_failure: NotWritten)
  let calendar = clock.calendar(transaction)
  resuming.handle(transaction, calendar, person_id, id, shown, now:)
  |> result.map_error(fn(reason) {
    case reason {
      resuming.Unknown -> Unknown
      resuming.DefinitionChanged -> DefinitionChanged
      resuming.NothingToStart -> NothingToStart
      resuming.NotWritten(failure) -> NotWritten(failure)
    }
  })
}

/// Pauses every trigger of everybody, for a restored database. Returns how many
/// were running.
pub const pause_every = manage.pause_every

/// Turns each due trigger into one run. Safe to call in several hubs at once.
pub fn fire(
  database: pog.Connection,
  now now: Int,
) -> Result(Int, storage.Failure) {
  use transaction <- storage.transaction(database, on_failure: fn(failure) {
    failure
  })
  firing.handle(
    fire_postgres.store(transaction),
    clock.calendar(transaction),
    now:,
  )
}

/// The runs that wait to be sent. Whoever sends one says how it ended; one that
/// stays is given again.
pub fn waiting(
  database: pog.Connection,
) -> Result(List(Waiting), storage.Failure) {
  runs.waiting(database)
}

/// `delivery` says what became of the message to the chat so far. What `deliver`
/// wrote before stays.
pub fn end(
  database: pog.Connection,
  run: Waiting,
  outcome: Outcome,
  delivery: Option(Delivery),
) -> Result(Nil, storage.Failure) {
  let #(state, note, conversation) = case outcome {
    Sent(conversation:) -> #("sent", "", conversation)
    Refused(note:) -> #("refused", note, "")
  }
  let #(delivered, why) =
    option.map(delivery, stored) |> option.unwrap(#("", ""))
  runs.end(
    database,
    run.trigger_id,
    run.slot,
    state,
    note,
    conversation,
    delivered,
    why,
  )
  |> result.replace(Nil)
}

/// Whether this exact run was sent, if it has settled.
pub const was_sent = runs.was_sent

/// Refuse the run if still waiting. True if this decision won.
pub const refuse_if_due = runs.refuse_if_due

/// As `refuse_if_due`, also pausing its trigger when the decision wins.
pub const pause_if_due = manage.pause_if_due

/// Says what became of the message of a run.
pub fn deliver(
  database: pog.Connection,
  trigger_id trigger_id: String,
  slot slot: Int,
  delivery delivery: Delivery,
) -> Result(Nil, storage.Failure) {
  let #(state, note) = stored(delivery)
  runs.set_delivery(database, trigger_id, slot, state, note)
}

/// A send that did not work, for this code. Returns for how many seconds sends
/// of this run have not worked.
pub const failing = runs.failing

/// Name, report and team of a trigger, also of one that was removed.
pub const reported = runs.reported

fn stored(delivery: Delivery) -> #(String, String) {
  case delivery {
    Pending(note:) -> #("waiting", note)
    Delivered -> #("delivered", "")
    Silent -> #("quiet", "")
    Failed(note:) -> #("failed", note)
  }
}

/// Bind a scripted run to its inbox message before their transaction commits.
pub const bind = runs.bind

/// The request key of one run, also on a repeated send.
pub const message_key = runs.message_key

/// Each run's request (key and text) with its script.
pub const scripts = runs.scripts

/// The newest runs of a trigger of this person.
pub fn history(
  database: pog.Connection,
  person_id person_id: String,
  id id: String,
) -> Result(List(Run), storage.Failure) {
  use rows <- result.map(runs.history(database, person_id, id))
  use row <- list.map(rows)
  let outcome = case row.state {
    "sent" -> Some(Sent(row.conversation))
    "refused" -> Some(Refused(row.note))
    _ -> None
  }
  let delivery = case row.delivery {
    "waiting" -> Some(Pending(row.delivery_note))
    "delivered" -> Some(Delivered)
    "quiet" -> Some(Silent)
    "failed" -> Some(Failed(row.delivery_note))
    _ -> None
  }
  Run(planned_at: row.planned_at, outcome:, delivery:)
}

/// Forgets the runs that ended longer ago than this.
pub const drop_old = runs.drop_old

pub const pause_conversations = manage.pause_conversations

pub const still_due = runs.still_due
