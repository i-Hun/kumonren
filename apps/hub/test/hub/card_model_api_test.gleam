import audit
import gleam/dynamic/decode
import gleam/json
import gleam/option.{None, Some}
import gleam/string
import hub/api_session_support as browser
import hub/company_people
import hub/context
import hub/model_choice_test
import hub/support
import hub/team_board/action
import hub/team_board/shared
import hub/team_board/start
import hub/team_board_support as board
import people
import task_models
import task_priority
import tasks

pub fn a_personal_assignment_checks_the_card_model_under_lock_test() -> Nil {
  assignment_race(False)
}

pub fn a_personal_assignment_checks_the_inherited_model_under_lock_test() -> Nil {
  assignment_race(True)
}

fn assignment_race(inherit: Bool) -> Nil {
  use world <- board.with_world
  let person = company_people.someone(world.database, "Owner").id
  let private = shared.personal(world.context, person, audit.Person(person))
  let board_id = shared.id(private)
  let id = support.fresh("draft")
  let assert Ok(_) =
    tasks.create_card(
      private.store,
      board_id,
      id,
      "Draft",
      "",
      shared.acceptance(private, Some("draft")),
      [],
      Some("draft"),
      None,
      Some("chat"),
      task_priority.normal,
    )
  let change = fn(model) {
    let key = support.fresh("change")
    case inherit {
      True -> task_models.configure(world.database, board_id, Some(model), key)
      False ->
        task_models.choose(world.database, board_id, id, 0, Some(model), key)
    }
  }
  let assert Ok(_) = change("first")
  let assert Ok(before) = shared.get(private, id)
  let assign = fn(model) {
    action.run(
      private,
      person,
      before,
      action.Wanted(
        "assign",
        None,
        Some("agent"),
        Some(0),
        None,
        None,
        [],
        None,
        None,
        model,
      ),
    )
  }
  // The edit commits after the API's last read but before assign takes its lock.
  let assert Ok(_) = change("second")
  assert assign(before.model) == Error(shared.ModelChanged)
  let assert Ok(still) = shared.get(private, id)
  assert still.assignee == Some("draft") && still.assignment_no == 0
  assert assign(Some("second")) == Ok(tasks.Applied)
  let assert Ok(_) = change("third")
  assert assign(Some("second")) == Ok(tasks.Repeated)
  let assert Ok(_) = tasks.cancel(private.store, board_id, id)
  Nil
}

pub fn a_start_cannot_spend_on_a_different_card_model_test() -> Nil {
  confirmation("start")
}

pub fn a_schedule_cannot_spend_on_a_different_board_default_test() -> Nil {
  confirmation("schedule")
}

fn confirmation(action: String) -> Nil {
  use world <- board.with_world
  let ctx = context.build(world.database, model_choice_test.settings(), None)
  let world = board.World(..world, context: support.with_sandboxes(ctx))
  let id = board.added(world, "Check price", "agent")
  let path = board.board_path(world.team) <> "/" <> id
  let team =
    shared.new(world.context, world.team, audit.Person(people.local_user.id))
  let assert Ok(before) = shared.get(team, id)
  let assert Some(seen) = before.model
  let send = fn(fields) {
    board.post(world, path <> "/actions", support.fresh("call"), [
      #("action", json.string(action)),
      #("revision", json.int(0)),
      #("start_at", json.int(2_000_000_000)),
      ..fields
    ])
  }
  let changed = [#("model", json.string("studio"))]
  case action {
    "start" -> {
      let assert #(200, _) =
        board.post(world, path <> "/model", "edit", [
          #("revision", json.int(0)),
          ..changed
        ])
      Nil
    }
    _ -> {
      let assert Ok(_) =
        task_models.configure(
          world.database,
          shared.id(team),
          Some("studio"),
          "edit",
        )
      Nil
    }
  }
  let conflict = #(409, "{\"error\":\"task_model_changed\"}")
  assert send([#("model", json.string(seen))]) == conflict
  assert send([]) == conflict
  assert board.revision(world, id) == 0
  assert string.contains(board.read(world, id), "\"start_at\":null")
  assert send(changed).0 == 200
  assert send(changed).0 == 200
}

pub fn an_edit_winning_the_claim_lock_cannot_change_the_confirmed_price_test() -> Nil {
  use world <- board.with_world
  let ctx = context.build(world.database, model_choice_test.settings(), None)
  let world = board.World(..world, context: support.with_sandboxes(ctx))
  let id = board.added(world, "Race", "agent")
  let team =
    shared.new(world.context, world.team, audit.Person(people.local_user.id))
  let assert Ok(before) = shared.get(team, id)
  let assert Ok(_) =
    task_models.configure(
      world.database,
      shared.id(team),
      Some("studio"),
      "edit",
    )
  let assert Error(_) = start.run(team, people.local_user.id, before, 0)
  assert board.revision(world, id) == 0
}

pub fn only_a_lead_changes_the_team_default_test() -> Nil {
  use world <- board.with_world
  let url = board.board_path(world.team) <> "/model"
  let clear = [#("model", json.null())]
  let assert #(200, before) = board.get(world, url)
  assert string.contains(before, "\"can_edit\":false")
  assert board.post(world, url, "remove", clear)
    == #(403, "{\"error\":\"not_allowed\"}")
  company_people.lead(
    world.database,
    world.admin,
    world.team,
    people.local_user.id,
  )
  let assert #(200, editable) = board.get(world, url)
  assert string.contains(editable, "\"can_edit\":true")
  let assert Ok(models) =
    json.parse(editable, decode.at(["models"], decode.list(decode.string)))
  assert models == [support.model]
  assert board.post(world, url, "bad", [#("model", json.string("unlisted"))])
    == #(422, "{\"error\":\"invalid_model\"}")
  let assert #(200, _) = board.post(world, url, "remove", clear)
  let id = board.added(world, "Without a default", "agent")
  assert board.act(world, id, "start", board.at(0))
    == #(409, "{\"error\":\"model_not_selected\"}")
  assert board.revision(world, id) == 0
  let choose = [#("model", json.string(support.model))]
  let assert #(200, _) = board.post(world, url, "set", choose)
  let assert #(200, repeat) = board.post(world, url, "remove", clear)
  assert string.contains(repeat, "\"replayed\":true")
  assert board.text(board.read(world, id), ["task", "model_source"])
    == "setting"
  assert board.post(world, url, "remove", choose).0 == 409
}

pub fn a_personal_card_never_takes_a_chat_or_scope_from_the_body_test() -> Nil {
  use world <- board.with_world
  let root = "/api/v1/board"
  let key = support.fresh("card")
  let card = [
    #("title", json.string(key)),
    #("chat_model", json.string(support.model)),
    #("board", json.string("team/" <> world.team)),
  ]
  let assert #(200, added) = board.post(world, root, key, card)
  assert string.contains(added, "\"model\":null")
  let id = board.text(added, ["task", "id"])
  let edit = root <> "/" <> id <> "/model"
  let selected = [#("model", json.string(support.model)), ..board.at(0)]
  let assert #(200, _) = board.post(world, edit, key, selected)
  let assert #(200, again) = board.post(world, root, key, card)
  assert board.text(again, ["task", "model_source"]) == "card"
  assert board.post(
      world,
      board.board_path(world.team) <> "/" <> id <> "/model",
      key,
      selected,
    ).0
    == 404
}

pub fn a_retired_model_can_only_replay_an_existing_personal_card_test() -> Nil {
  use world <- board.with_world
  let offered =
    board.World(
      ..world,
      context: context.build(world.database, model_choice_test.settings(), None),
    )
  let path = "/api/v1/board"
  let key = support.fresh("retry")
  let card = [
    #("title", json.string("Keep my first choice")),
    #("model", json.string("studio")),
  ]
  let assert #(200, first) = board.post(offered, path, key, card)
  let assert #(200, again) = board.post(world, path, key, card)
  assert board.text(first, ["task", "id"]) == board.text(again, ["task", "id"])
  assert string.contains(again, "\"replayed\":true")
  let fresh = support.fresh("fresh")
  assert board.post(world, path, fresh, card)
    == #(422, "{\"error\":\"invalid_model\"}")
  let assert #(200, created) = board.post(offered, path, fresh, card)
  assert string.contains(created, "\"replayed\":false")
}

pub fn a_person_sets_a_default_only_for_their_own_cards_test() -> Nil {
  use world <- board.with_world
  let #(context, session, _) = browser.company(world.context, "Owner")
  let post = fn(path, key, fields) {
    let request =
      support.post("/api/v1/board" <> path, "", key, fields)
      |> browser.with_cookie(session.cookie)
      |> browser.with_key(session.form_key)
    support.send(context, request)
  }
  let model = #("model", json.string(support.model))
  let assert #(200, _) = post("/model", "default", [model])
  let title = #("title", json.string("On my board"))
  let assert #(200, card) = post("", "card", [title])
  assert board.text(card, ["task", "model_source"]) == "setting"
  assert board.text(card, ["task", "model"]) == support.model
  let assert #(200, own) = post("", "override", [title, model])
  assert board.text(own, ["task", "model_source"]) == "card"
  let id = board.text(card, ["task", "id"])
  let edit = "/api/v1/board/" <> id <> "/model"
  assert board.post(world, edit, "cross", [model, ..board.at(0)]).0 == 404
  let assert #(200, other) = board.get(world, "/api/v1/board/model")
  assert string.contains(other, "\"model\":null")
}

pub fn a_card_choice_is_idempotent_and_cannot_change_a_live_attempt_test() -> Nil {
  use world <- board.with_world
  let root = board.board_path(world.team)
  let title = #("title", json.string("Fixed"))
  let model = #("model", json.string(support.model))
  let fields = [title, model, #("assignee", json.string("agent"))]
  let assert #(200, added) = board.post(world, root, "fixed", fields)
  assert board.text(added, ["task", "model_source"]) == "card"
  let id = board.text(added, ["task", "id"])
  let url = root <> "/" <> id <> "/model"
  let clear = [#("model", json.null()), ..board.at(0)]
  let assert #(200, _) = board.post(world, url, "clear", clear)
  let assert #(200, again) = board.post(world, root, "fixed", fields)
  assert board.text(again, ["task", "model_source"]) == "setting"
  assert board.post(world, root, "fixed", [
      title,
      #("assignee", json.string("agent")),
    ]).0
    == 409
  assert board.post(world, url, "bad", [
      #("model", json.string("unknown")),
      ..board.at(0)
    ]).0
    == 422
  let assert #(200, _) = board.act(world, id, "start", board.at(0))
  assert board.post(world, url, "too-late", [model, ..board.at(1)]).0 == 409
  let assert #(200, repeated) = board.post(world, url, "clear", clear)
  assert string.contains(repeated, "\"replayed\":true")
}

pub fn a_plan_is_atomic_and_a_changed_batch_is_not_a_retry_test() -> Nil {
  use world <- board.with_world
  let root = board.board_path(world.team)
  let plan = fn(titles) {
    let cards =
      json.array(titles, fn(title) {
        json.object([
          #("title", json.string(title)),
          #("assignee", json.string("agent")),
        ])
      })
    board.post(world, root <> "/plan", "cards", [
      #("cards", cards),
      #("model", json.string(support.model)),
    ])
  }
  assert plan(["First", " "]).0 == 422
  let assert #(200, empty) = board.get(world, root)
  assert !string.contains(empty, "First")
  let assert #(200, made) = plan(["First", "Next"])
  let assert Ok(sources) =
    json.parse(
      made,
      decode.at(
        ["tasks"],
        decode.list(decode.at(["model_source"], decode.string)),
      ),
    )
  assert sources == ["card", "card"]
  let assert #(200, repeat) = plan(["First", "Next"])
  assert string.contains(repeat, "\"replayed\":true")
  assert plan(["First"]).0 == 409
  assert plan(["First", "Next", "Another"]).0 == 409
  assert plan([]).0 == 422
}
