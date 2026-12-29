//// A database that lacks what the choice of a model needs is a defect: it goes
//// to the log and ends the request. Only a lost database is worth a repeat.

import audit
import gleam/list
import gleam/option.{None, Some}
import hub/chain_choice
import hub/compaction
import hub/context.{type Context, Context}
import hub/delegation_support as split
import hub/goal_support as goal
import hub/model_chain
import hub/model_chain_support as chain
import hub/model_choice
import hub/model_setting
import hub/openapi_broken as broken
import hub/reply
import hub/support
import hub/team_board/judge
import hub/team_board/shared
import hub/team_board_support as board
import identity
import models
import pog
import sessions
import wisp
import wisp/simulate

/// Runs without this table, in a transaction that is rolled back.
fn without(
  context: Context,
  schema: String,
  table: String,
  run: fn(Context) -> a,
) -> a {
  let outcome = {
    use tx <- pog.transaction(context.database)
    let assert Ok(_) =
      pog.query(
        "alter table "
        <> schema
        <> "."
        <> table
        <> " rename to "
        <> table
        <> "_away",
      )
      |> pog.execute(tx)
    // The pool of a test has one connection, so every read goes through this.
    let within = context.build(tx, support.configuration(), None)
    Error(run(
      Context(
        ..context,
        database: tx,
        conversations: within.conversations,
        is_active: within.is_active,
      ),
    ))
  }
  let assert Error(pog.TransactionRolledBack(answer)) = outcome
  answer
}

fn reached() -> wisp.Response {
  wisp.response(200)
}

fn told(response: wisp.Response) -> #(Int, String) {
  #(response.status, simulate.read_body(response))
}

fn grant(context: Context, turn: support.Turn) -> identity.Grant {
  let assert Ok(grant) =
    identity.verify_turn_token(
      context.turn_key,
      context.clock,
      token: turn.token,
      turn_id: turn.id,
    )
  grant
}

fn chained(context: Context) -> #(Int, String) {
  chain_choice.chained(
    context,
    True,
    Some(#("person/local", "chat", "chat")),
    fn(_) { reached() },
  )
  |> told
}

pub fn backups_that_cannot_be_read_are_a_defect_test() -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  assert broken.database_defect(context, chained)
    == #(500, "{\"error\":\"internal\"}")
  assert broken.database_away(context, chained)
    == #(503, "{\"error\":\"try_again\"}")
}

pub fn the_sends_of_a_chain_that_cannot_be_read_are_a_defect_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [#("a", chain.Answers)])
  let grant = grant(world.context, world.turn)
  let run = fn(context: Context) {
    let ask =
      model_chain.ask(
        context,
        context,
        grant,
        grant.turn_id,
        grant.turn_id <> "/model-1",
        "{}",
        None,
        fn(_) { Error(models.unknown_image) },
        fn(scoped) { scoped.route },
      )
    model_chain.run(context, None, ask, fn() { Error(models.InvalidInput) })
  }
  let assert Error(model_chain.Refused(models.MeterRefused(_))) =
    broken.database_defect(world.context, run)
  assert broken.database_away(world.context, run)
    == Error(model_chain.Refused(models.MeterUnavailable))
}

fn asking(
  context: Context,
  grant: identity.Grant,
) -> Result(models.Completion, model_chain.Halt) {
  let ask =
    model_chain.ask(
      context,
      context,
      grant,
      grant.turn_id,
      grant.turn_id <> "/model-1",
      "{\"messages\":[]}",
      None,
      fn(_) { Error(models.unknown_image) },
      fn(scoped) { scoped.route },
    )
  model_chain.complete(context, model_chain.Chain([]), ask)
}

/// A send without a known outcome is looked up among the saved answers.
pub fn answers_that_cannot_be_read_now_are_asked_for_again_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [#("a", chain.Lost)])
  let grant = grant(world.context, world.turn)
  let assert Some(context) = model_choice.scoped(world.context, grant.model)
  let assert Error(model_chain.Refused(models.OutcomeUnknown(..))) =
    asking(context, grant)
  assert broken.answers_away(context, asking(_, grant))
    == Error(model_chain.Refused(models.MeterUnavailable))
  let assert Error(model_chain.Refused(models.MeterRefused(_))) =
    broken.answers_defect(context, asking(_, grant))
  Nil
}

/// The money is spent and the answer is there: only the marks were not cleared.
pub fn a_paid_answer_survives_a_defect_after_it_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [#("a", chain.Answers)])
  let grant = grant(world.context, world.turn)
  let assert Some(context) = model_choice.scoped(world.context, grant.model)
  use context, lose_tables <- broken.database_defect_later(context)
  let provider =
    models.provider(fn(_) {
      lose_tables()
      Ok(models.Answer("a", "{\"content\":\"done\"}", 100, 10, 0, 0))
    })
  let assert Ok(done) =
    asking(Context(..context, provider: Some(provider)), grant)
  assert done.output == "{\"content\":\"done\"}"
}

/// Two cards name one turn with different models. No repeat changes that, so the
/// engine must not ask for the same turn for ever.
pub fn a_turn_whose_model_cannot_be_chosen_ends_at_its_claim_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [#("a", chain.Answers)])
  let claim = fn(context) { support.claim(context, world.turn.claim_key) }
  list.each(["one", "two"], fn(model) { bound(database, world, model) })
  assert broken.database_away(world.context, claim).0 == 503
  assert support.states(world.context, world.session) == [sessions.Running]
  assert claim(world.context).0 == 204
  assert support.states(world.context, world.session)
    == [sessions.Failed("model_no_answer")]
}

fn bound(database: pog.Connection, world: chain.World, model: String) -> Nil {
  let id = support.fresh("card")
  use sql <- list.each([
    "insert into tasks.task (task_id, board_id, title, body, review_required,
       created_parents, status, claim_no)
     values ($1, 'person/' || $1, $2, $3 || $4, false, '{}', 'done', 1)",
    "insert into tasks.claim (task_id, claim_no, claim_key, worker_id, model,
       model_source)
     values ($1, 1, $1, $3 || $4, $2, 'card')",
    "insert into tasks.thread_run (task_id, claim_no, session_id, turn_id,
       starter)
     values ($1, 1, $3, $4, $2)",
  ])
  let assert Ok(_) =
    pog.query(sql)
    |> pog.parameter(pog.text(id))
    |> pog.parameter(pog.text(model))
    |> pog.parameter(pog.text(world.session))
    |> pog.parameter(pog.text(world.turn.id))
    |> pog.execute(database)
  Nil
}

pub fn a_spare_that_cannot_be_looked_up_is_a_defect_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [#("a", chain.Answers)])
  let additional =
    list.map(world.context.additional_models, fn(model) {
      model_setting.Model(..model, spare_for: Some(world.context.model))
    })
  let context = Context(..world.context, additional_models: additional)
  let spare = fn(context) {
    model_choice.spare(context, "turn/model-1", "turn", "turn")
  }
  let assert Error(models.MeterRefused(_)) =
    broken.database_defect(context, spare)
  let assert Error(models.MeterUnavailable) =
    broken.database_away(context, spare)
  Nil
}

pub fn a_part_whose_split_cannot_be_read_is_a_defect_test() -> Nil {
  use world <- split.with_board
  let lead = split.lead(world)
  let part = split.part(support.fresh("Unread"), "")
  split.splits(world.context, lead.turn, [part])
  let #(worker, _) = split.take(world.context, part.title)
  let session = grant(world.context, worker).session_id
  let answer = {
    use context <- without(world.context, "delegation", "part")
    model_choice.at_claim(
      context,
      session,
      worker.id,
      fn(code) { reply.problem(code, 409) },
      fn(_) { reached() },
    )
    |> told
  }
  split.finish(world.context, worker, "Done")
  assert answer == #(409, "{\"error\":\"model_no_answer\"}")
}

pub fn a_summary_whose_backups_cannot_be_read_is_a_defect_test() -> Nil {
  use database <- support.with_database
  use world <- chain.world(database, [#("a", chain.Answers)])
  let answer = {
    use context <- without(world.context, "tasks", "purpose_backup")
    compaction.require(
      context,
      context,
      grant(world.context, world.turn),
      fn(_) { reached() },
    )
    |> told
  }
  assert answer == #(500, "{\"error\":\"internal\"}")
}

pub fn a_judge_whose_backups_cannot_be_read_reports_a_defect_test() -> Nil {
  use world <- board.with_world
  let #(_, criterion) = goal.started(world, [])
  let #(turn, _) = goal.take(world, criterion)
  let session = grant(world.context, turn).session_id
  let asked = {
    use context <- without(world.context, "tasks", "purpose_backup")
    judge.ask(
      shared.new(context, world.team, audit.Engine),
      session,
      turn.id,
      criterion,
      "Draft",
      "",
      fn() { True },
    )
  }
  let assert Error(shared.Turn(sessions.StoreDefect(_))) = asked
  Nil
}
