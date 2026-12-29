//// The personal board. The hub chooses it from the owner of the live turn;
//// neither a person nor the engine can name somebody else's board.

import audit
import gleam/bool
import gleam/dynamic/decode
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import hub/card_files
import hub/card_model
import hub/card_priority
import hub/context.{type Context}
import hub/personal_add
import hub/personal_changes as changes
import hub/personal_plan as plan
import hub/personal_work.{type Call} as work
import hub/reply
import hub/split_guard
import hub/stuck_actions
import hub/task_answer.{type Answer, type Problem, ForAgent, One, Refused}
import hub/tasks_request.{type Wanted}
import hub/team_board/shared
import hub/team_board/stuck_state
import hub/turn_access
import hub/waiting_actions
import task_comments
import task_models
import tasks
import wisp.{type Request, type Response}

pub fn call(request: Request, context: Context, turn_id: String) -> Response {
  use _ <- turn_access.require_turn(request, context, turn_id)
  use key <- turn_access.require_key(request)
  use body <- wisp.require_json(request)
  use grant <- turn_access.require_turn(request, context, turn_id)
  use right <- turn_access.require_claim(context, grant)
  let refused = fn() {
    turn_access.tool_refused(context, grant)
    reply.problem("tool_denied", 403)
  }
  use <- bool.lazy_guard(
    grant.written_agent != None || right.team != None,
    refused,
  )
  use <- turn_access.require_no_key(context, grant)
  // An executor of a personal split manages no cards, as one of a team.
  let part = split_guard.part_of(context, grant.session_id, grant.turn_id)
  use <- bool.lazy_guard(part == Error(split_guard.Unread), fn() {
    reply.problem("try_again", 503)
  })
  use <- bool.lazy_guard(part != Ok(None), refused)
  case decode.run(body, tasks_request.decoder()) {
    Error(_) -> reply.problem("invalid_body", 422)
    // Files go to the bucket, so outside the transaction of the other actions.
    Ok(wanted)
      if wanted.action == "files"
      || wanted.action == "attach"
      || wanted.action == "download"
    -> card_files.tool(context, grant, right.person, wanted)
    Ok(wanted) ->
      work.run(context, grant, key, board_of(right.person), act(
        _,
        right.person,
        wanted,
      ))
      |> task_answer.respond
  }
}

pub fn board_of(person_id: String) -> String {
  "person/" <> person_id
}

/// A call that has decided about a stuck card already answers with the card.
fn act(call: Call, owner: String, wanted: Wanted) -> Result(Answer, Problem) {
  use repeat <- result.try(case wanted.task {
    None -> Ok(False)
    Some(id) -> stuck_actions.repeated(call, id)
  })
  use <- bool.lazy_guard(repeat, fn() {
    named(wanted, fn(id) { work.get(call, id) |> result.map(One) })
  })
  use _ <- result.try(stuck_actions.names_model(
    call,
    owner,
    option.flatten(wanted.model) != None
      || list.any(wanted.cards, fn(card) { card.model != None }),
  ))
  fresh(call, owner, wanted)
}

/// A blocked card assigned to the agent uses the stuck-card action.
fn stuck_or(
  call: Call,
  wanted: Wanted,
  stuck: fn(String) -> Result(Nil, Problem),
  otherwise: fn() -> Result(Answer, Problem),
) -> Result(Answer, Problem) {
  use id <- named(wanted)
  use task <- result.try(work.get(call, id))
  case task.status == tasks.Blocked && task.assignee == Some(shared.agent) {
    True -> card(call, wanted, stuck)
    False -> otherwise()
  }
}

fn fresh(call: Call, owner: String, wanted: Wanted) -> Result(Answer, Problem) {
  use <- bool.guard(
    wanted.action != "drop" && wanted.replacement != None,
    Error(Refused(tasks.Invalid("replacement"))),
  )
  use <- bool.guard(
    wanted.action != "add"
      && wanted.action != "link"
      && wanted.action != "unlink"
      && { wanted.assignee != None || wanted.waits_for != [] },
    Error(Refused(tasks.Invalid("action"))),
  )
  // Never drop a priority that was asked for.
  use <- bool.guard(
    wanted.priority != None
      && wanted.action != "add"
      && wanted.action != "priority",
    Error(Refused(tasks.Invalid("priority"))),
  )
  let change = fn(run) {
    use id <- named(wanted)
    use _ <- result.try(work.lock_plan(call, id))
    run(id) |> result.map(One)
  }
  case wanted.action {
    "list" ->
      tasks.list(call.store, board_id: call.board)
      |> task_answer.refusable
      |> result.map(ForAgent(_, card_model.names(call.context)))
    "read" -> named(wanted, work.read(call, owner, _))
    "add" -> personal_add.add(call, owner, wanted) |> result.map(One)
    "plan" ->
      case plan.of_cards(wanted.cards) {
        False -> plan.steps(call, option.flatten(wanted.model), wanted.cards)
        True ->
          plan.project(
            call,
            owner,
            wanted.card.title,
            wanted.card.body,
            option.flatten(wanted.model),
            wanted.cards,
          )
      }
    "link" ->
      stuck_or(
        call,
        wanted,
        stuck_actions.split(call, owner, _, wanted.waits_for),
        fn() {
          card(call, wanted, changes.relink(
            call,
            owner,
            _,
            wanted.waits_for,
            True,
          ))
        },
      )
    "unlink" ->
      card(call, wanted, changes.relink(call, owner, _, wanted.waits_for, False))
    "edit" -> {
      let tasks_request.Card(title, body) = wanted.card
      stuck_or(
        call,
        wanted,
        stuck_actions.correct(call, owner, _, title, body),
        fn() { card(call, wanted, changes.edit(call, owner, _, title, body)) },
      )
    }
    "model" ->
      stuck_or(
        call,
        wanted,
        stuck_actions.choose_model(
          call,
          owner,
          _,
          wanted.model,
          wanted.revision,
        ),
        fn() { change(choose(call, wanted, _)) },
      )
    "priority" -> named(wanted, prioritize(call, wanted, _))
    "start" -> start(call, owner, wanted, change)
    "accept" -> card(call, wanted, waiting_actions.accept(call, owner, _))
    "send_back" ->
      card(call, wanted, waiting_actions.send_back(
        call,
        owner,
        _,
        wanted.card.body,
      ))
    "answer" ->
      card(call, wanted, stuck_actions.answer(call, owner, _, wanted.card.body))
    "checkout" -> change(work.checkout(call, _))
    "done" -> change(work.done(call, _))
    "drop" -> drop(call, owner, wanted)
    _ -> Error(Refused(tasks.Invalid("action")))
  }
}

/// A rough idea is started by working it out; a blocked card, again.
fn start(
  call: Call,
  owner: String,
  wanted: Wanted,
  change: fn(fn(String) -> Result(tasks.Task, Problem)) ->
    Result(Answer, Problem),
) -> Result(Answer, Problem) {
  use id <- named(wanted)
  use task <- result.try(work.get(call, id))
  case task.assignee == Some(stuck_state.draft) {
    True -> card(call, wanted, waiting_actions.start_idea(call, owner, _))
    False ->
      stuck_or(call, wanted, stuck_actions.restart(call, owner, _), fn() {
        change(work.start(call, _))
      })
  }
}

/// A card that runs on its own is cancelled; a step of the chat is dropped.
fn drop(call: Call, owner: String, wanted: Wanted) -> Result(Answer, Problem) {
  use id <- named(wanted)
  use task <- result.try(work.get(call, id))
  case task.assignee {
    Some(_) ->
      stuck_actions.dropping(call, owner, id, fn() {
        card(call, wanted, changes.cancel(call, _, wanted.replacement))
      })
    None -> {
      use <- bool.guard(
        wanted.replacement != None,
        Error(Refused(tasks.Invalid("replacement"))),
      )
      use _ <- result.try(work.lock_plan(call, id))
      work.drop(call, id) |> result.map(One)
    }
  }
}

fn card(
  call: Call,
  wanted: Wanted,
  run: fn(String) -> Result(Nil, Problem),
) -> Result(Answer, Problem) {
  use id <- named(wanted)
  use _ <- result.try(run(id))
  work.get(call, id) |> result.map(One)
}

fn named(
  wanted: Wanted,
  run: fn(String) -> Result(Answer, Problem),
) -> Result(Answer, Problem) {
  case wanted.task {
    None -> Error(Refused(tasks.Invalid("task")))
    Some(id) -> run(id) |> result.map_error(task_answer.field("task"))
  }
}

fn choose(
  call: Call,
  wanted: Wanted,
  task: String,
) -> Result(tasks.Task, Problem) {
  use model <- result.try(option.to_result(
    wanted.model,
    Refused(tasks.Invalid("model")),
  ))
  use revision <- result.try(option.to_result(
    wanted.revision,
    Refused(tasks.Invalid("revision")),
  ))
  use outcome <- result.try(
    task_models.choose(
      call.tx,
      call.board,
      task,
      revision,
      model,
      work.derived(call, "model", []),
    )
    |> task_answer.refusable,
  )
  use _ <- result.try(personal_add.validate(call, outcome, model))
  work.get(call, task)
}

/// Any open card of the board takes a priority, assigned ones too.
fn prioritize(
  call: Call,
  wanted: Wanted,
  id: String,
) -> Result(Answer, Problem) {
  use priority <- result.try(
    card_priority.named(wanted.priority) |> task_answer.refusable,
  )
  use _ <- result.try(
    task_comments.prioritize(
      call.tx,
      call.board,
      id,
      audit.Engine,
      work.derived(call, "priority", []),
      priority,
    )
    |> task_answer.refusable,
  )
  work.get(call, id) |> result.map(One)
}
