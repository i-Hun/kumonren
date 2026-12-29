import approval_rules
import approvals
import audit
import autonomy_store
import exception
import gleam/dict
import gleam/option.{None, Some}
import gleam/string
import hub/autonomy
import hub/call_review
import hub/company_people
import hub/context.{type Context, Context, Conversations}
import hub/group_review.{Coverage}
import hub/mcp/caller
import hub/mcp/tools_support
import hub/named_approvers
import hub/person_calls
import hub/send_record
import hub/send_support
import hub/support
import identity
import models
import people
import person_autonomy
import rights
import sessions
import storage

fn fixture(run: fn(Context, identity.Grant, String) -> Nil) -> Nil {
  use hub <- tools_support.hub_at(autonomy.Full, tools_support.Works, fn(_) {
    Nil
  })
  let context = hub.context
  let database = hub.database
  let #(session, turn) = send_support.claimed(context)
  let assert Ok(grant) =
    identity.read_turn_token(context.turn_key, context.clock, token: turn.token)
  let tool = hub.server <> "/find"
  let assert Ok(Nil) =
    approval_rules.put(
      database,
      tool:,
      approvers: ["local", approval_rules.automatic],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(database, tool)
  })
  let set = fn(value) {
    let assert Ok(Nil) = {
      use tx <- storage.transaction(database, autonomy_store.NotStored)
      autonomy_store.set_tool(tx, "local", tool, value)
    }
  }
  use <- exception.defer(fn() { set(None) })
  assert grant.session_id == session
  run(context, grant, tool)
}

fn ask(
  context: Context,
  grant: identity.Grant,
  id: String,
  tool: String,
  arguments: String,
  asking: List(String),
) -> Nil {
  let assert Ok(Nil) =
    named_approvers.ask(
      context,
      request_id: id,
      call_id: id,
      grant:,
      tool:,
      arguments:,
      person: "local",
      asking:,
    )
  Nil
}

fn require_person(context: Context, tool: String) -> Nil {
  let assert Ok(Nil) = {
    use tx <- storage.transaction(context.database, autonomy_store.NotStored)
    autonomy_store.set_tool(tx, "local", tool, Some(person_autonomy.AskMe))
  }
  Nil
}

pub fn send_rule_wins_over_send_aspect_but_not_the_company_limit_test() -> Nil {
  let settings =
    person_autonomy.Settings(
      mode: person_autonomy.Limited,
      changes: dict.new(),
      tools: dict.from_list([#("send", person_autonomy.AgentDecides)]),
    )
  let asks = fn(level, settings) {
    let resolved = person_autonomy.resolve(level, settings, None)
    person_calls.asks_send(person_calls.ByPerson(resolved:, card: None))
  }
  assert asks(person_autonomy.ReversibleOnly, settings)
  assert !asks(person_autonomy.Unlimited, settings)
  let wants =
    person_autonomy.Settings(
      mode: person_autonomy.Yolo,
      changes: dict.new(),
      tools: dict.from_list([#("send", person_autonomy.AskMe)]),
    )
  assert asks(person_autonomy.Unlimited, wants)
}

pub fn explicit_rule_keeps_only_the_named_human_for_a_group_test() -> Nil {
  use context, grant, tool <- fixture
  require_person(context, tool)
  let id = support.fresh("question")
  ask(context, grant, id, caller.call_tools, "1 call.\n1. " <> tool <> "\n{}", [
    tool,
  ])
  assert approval_rules.asked_of(context.database, id) == Ok(["local"])
}

pub fn a_rule_on_a_covered_plan_step_can_require_a_human_test() -> Nil {
  use context, grant, tool <- fixture
  let other = string.replace(tool, "/find", "/drop")
  let check = fn() {
    use tx <- storage.transaction(context.database, call_review.refusal)
    call_review.automatic(
      context,
      tx,
      grant,
      Some(Coverage([tool], [tool, other], True)),
    )
  }
  assert check() == Ok(True)
  let assert Ok(Nil) =
    approval_rules.put(
      context.database,
      tool: other,
      approvers: ["local"],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(context.database, other)
  })
  assert check() == Ok(False)
}

pub fn an_unavailable_named_human_leaves_a_manual_question_test() -> Nil {
  use context, grant, tool <- fixture
  let reviewer =
    company_people.someone(context.database, "Unavailable reviewer").id
  let assert Ok(Nil) =
    people.disable(
      people.postgres(context.database),
      person_id: reviewer,
      by: audit.Engine,
    )
  let assert Ok(Nil) =
    approval_rules.put(
      context.database,
      tool:,
      approvers: [reviewer, approval_rules.automatic],
      person: "local",
    )
  let request_id = support.fresh("question")
  assert named_approvers.ask(
      context,
      request_id:,
      call_id: request_id,
      grant:,
      tool:,
      arguments: "{}",
      person: "local",
      asking: [tool],
    )
    == Ok(Nil)
  let assert Ok(Some(question)) =
    approvals.find_question(context.database, request_id)
  assert question.state == approvals.Open
  assert approval_rules.asked_of(context.database, request_id) == Ok([reviewer])
}

pub fn an_unread_policy_does_not_create_a_question_test() -> Nil {
  use context, grant, tool <- fixture
  let conversations =
    Conversations(..context.conversations, right: fn(_) { Error(rights.Denied) })
  let context = Context(..context, conversations:)
  let request_id = support.fresh("question")
  assert named_approvers.ask(
      context,
      request_id:,
      call_id: request_id,
      grant:,
      tool:,
      arguments: "{}",
      person: "local",
      asking: [tool],
    )
    == Error(named_approvers.Refused(approvals.TryAgain))
  assert approvals.find_question(context.database, request_id) == Ok(None)
}

pub fn a_group_with_no_common_human_does_not_create_a_question_test() -> Nil {
  use context, grant, tool <- fixture
  let other = support.fresh("other") <> "/inspect"
  let assert Ok(Nil) =
    approval_rules.put(
      context.database,
      tool: other,
      approvers: ["another", approval_rules.automatic],
      person: "local",
    )
  use <- exception.defer(fn() {
    let assert Ok(_) = approval_rules.remove(context.database, other)
  })
  require_person(context, tool)
  let request_id = support.fresh("question")
  assert named_approvers.ask(
      context,
      request_id:,
      call_id: request_id,
      grant:,
      tool: caller.call_tools,
      arguments: "2 calls.\n1. " <> tool <> "\n2. " <> other,
      person: "local",
      asking: [tool, other],
    )
    == Error(named_approvers.NoCommonApprover)
  assert approvals.find_question(context.database, request_id) == Ok(None)
}

pub fn pending_question_keeps_its_named_human_after_settings_change_test() -> Nil {
  use context, grant, tool <- fixture
  let id = support.fresh("question")
  ask(context, grant, id, tool, "{}", [tool])
  assert approval_rules.asked_of(context.database, id)
    == Ok([approval_rules.automatic, "local"])
  require_person(context, tool)
  ask(context, grant, id, tool, "{}", [tool])
  assert approval_rules.asked_of(context.database, id) == Ok(["local"])
}

pub fn revised_settings_leave_a_simulated_automatic_question_open_test() -> Nil {
  use context, grant, tool <- fixture
  let call_id = support.fresh("call")
  let id = send_record.request_id(grant.turn_id, call_id)
  let assert Ok(Nil) =
    named_approvers.ask(
      context,
      request_id: id,
      call_id:,
      grant:,
      tool:,
      arguments: "{}",
      person: "local",
      asking: [tool],
    )
  let assert Ok(Some(before)) = approvals.find_question(context.database, id)
  let assert Ok(_) =
    approvals.decide(
      approvals.postgres(context.database),
      request_id: id,
      person: approval_rules.automatic,
      action_digest: before.action_digest,
      decision: approvals.Approve,
    )
  require_person(context, tool)
  let checked = {
    use tx <- storage.transaction(context.database, named_approvers.refusal)
    let assert Ok(_) =
      sessions.lock_claim(
        tx,
        grant.session_id,
        grant.turn_id,
        grant.claim_number,
      )
    named_approvers.check_answer(context, tx, grant, call_id, tool, "{}")
  }
  assert checked == Ok(named_approvers.Reask)
  let assert Ok(Some(q)) = approvals.find_question(context.database, id)
  assert q.state == approvals.Open
  assert q.expires_at == before.expires_at
  assert approval_rules.asked_of(context.database, id) == Ok(["local"])
  assert approvals.find_send(context.database, grant.turn_id, call_id)
    == Ok(None)
}

pub fn configured_automation_stores_the_inert_review_without_dispatch_test() -> Nil {
  use context, grant, tool <- fixture
  let provider =
    models.provider(fn(request) {
      Ok(models.Answer(request.route, automatic_yes, 100, 10, 0, 0))
    })
  let id = support.fresh("question")
  ask(Context(..context, provider: Some(provider)), grant, id, tool, "{}", [
    tool,
  ])
  let assert Ok(Some(q)) = approvals.find_question(context.database, id)
  assert q.state == approvals.Approved
  assert approvals.find_send(context.database, grant.turn_id, id) == Ok(None)
}

const automatic_yes = "{\"content\":\"{\\\"allow\\\":true}\",\"tool_calls\":[]}"

pub fn policy_changed_while_the_inert_reviewer_answers_stays_human_test() -> Nil {
  use context, grant, tool <- fixture
  let provider =
    models.provider(fn(request) {
      require_person(context, tool)
      Ok(models.Answer(request.route, automatic_yes, 100, 10, 0, 0))
    })
  let request_id = support.fresh("question")
  ask(
    Context(..context, provider: Some(provider)),
    grant,
    request_id,
    tool,
    "{}",
    [tool],
  )
  let assert Ok(Some(q)) = approvals.find_question(context.database, request_id)
  assert q.state == approvals.Open
  assert approval_rules.asked_of(context.database, request_id) == Ok(["local"])
}
