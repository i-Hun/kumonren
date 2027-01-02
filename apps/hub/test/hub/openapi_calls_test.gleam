//// Every operation of `docs/openapi.json` through the server: success and each
//// error. An operation must show every status that the document lists for it.
//// Each test walks one area of the document, because a test has 50 seconds.
//// `area` puts every operation into one, so an operation without calls fails.

import gleam/http.{Delete, Get, Post, Put}
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import hub/openapi.{type Operation}
import hub/openapi_account_calls
import hub/openapi_agent_calls
import hub/openapi_approval_calls
import hub/openapi_audit_calls
import hub/openapi_autonomy_calls
import hub/openapi_board_calls
import hub/openapi_broken as broken
import hub/openapi_browser_session_calls
import hub/openapi_calls
import hub/openapi_card_calls
import hub/openapi_checkpoint_calls
import hub/openapi_connection_calls
import hub/openapi_conversation_calls
import hub/openapi_curator_calls
import hub/openapi_dictation_calls
import hub/openapi_erase_calls
import hub/openapi_event_calls
import hub/openapi_host_calls
import hub/openapi_key_calls
import hub/openapi_live_calls
import hub/openapi_machine_calls
import hub/openapi_mcp_server_calls
import hub/openapi_memory_calls
import hub/openapi_people_calls
import hub/openapi_personal_calls
import hub/openapi_provider_calls
import hub/openapi_question_calls
import hub/openapi_sandbox_calls
import hub/openapi_setup_calls
import hub/openapi_sign_in_calls
import hub/openapi_sign_in_settings_calls
import hub/openapi_skill_calls
import hub/openapi_skill_sharing_calls
import hub/openapi_speech_calls
import hub/openapi_team_calls
import hub/openapi_team_profile_calls
import hub/openapi_thread_calls
import hub/openapi_trigger_calls
import hub/openapi_webhook_calls
import hub/openapi_wiki_calls
import hub/support

type Area {
  Curator
  BrowserSession
  DelegationSettings
  Limits
  Quarantine
  Memories
  TeamBoard
  TeamProfiles
  PersonalBoard
  ModelPurposes
  Teams
  Roles
  Sharing
  Skills
  Keys
  Machines
  Notifications
  Triggers
  Wiki
  Conversations
  Approvals
  Installation
  People
  Agents
  Voice
  Places
  /// Whatever no other area takes, so also an operation that nobody calls.
  Rest
}

fn area(path: String) -> Area {
  case path {
    "/api/v1/setup" | "/api/v1/setup/" <> _ | "/api/v1/version" -> Installation
    "/api/v1/sign-in"
    | "/api/v1/browser-session"
    | "/api/v1/me"
    | "/api/v1/me/language" -> BrowserSession
    "/api/v1/autonomy/delegation" -> DelegationSettings
    "/api/v1/teams/{team}/autonomy"
    | "/api/v1/teams/{team}/autonomy/critical"
    | "/api/v1/board/{task}/autonomy"
    | "/api/v1/teams/{team}/board/{task}/autonomy" -> Limits
    "/api/v1/agent-quarantine" <> _ -> Quarantine
    "/api/v1/wiki/" <> _ -> Wiki
    "/api/v1/memories" <> _ | "/api/v1/teams/{team}/memories" <> _ -> Memories
    "/api/v1/teams/{team}/board" <> _ -> TeamBoard
    "/api/v1/team-profiles"
    | "/api/v1/teams/{team}/profile"
    | "/api/v1/teams/{team}/people" -> TeamProfiles
    "/api/v1/board" <> _ -> PersonalBoard
    "/api/v1/model-purposes" | "/api/v1/teams/{team}/model-purposes" ->
      ModelPurposes
    "/api/v1/teams"
    | "/api/v1/teams/{team}/members" <> _
    | "/api/v1/mattermost" <> _
    | "/api/v1/shared-chats" <> _
    | "/api/v1/background"
    | "/api/v1/instructions" -> Roles
    "/api/v1/teams/{team}/keys" -> Keys
    "/api/v1/thread-destinations" <> _
    | "/api/v1/autonomy" <> _
    | "/api/v1/sandbox-hosts"
    | "/api/v1/teams/{team}/sandbox-hosts" -> Places
    "/api/v1/teams/" <> _ -> Teams
    "/api/v1/skills/{name}/access" | "/api/v1/skill-proposals" <> _ -> Sharing
    "/api/v1/skill-curator/" <> _ -> Curator
    "/api/v1/skills" <> _ | "/api/v1/skill-imports" -> Skills
    "/api/v1/notifications" | "/api/v1/keys/{id}/notifications" -> Notifications
    "/api/v1/keys" <> _ -> Keys
    "/api/v1/machine" <> _ | "/api/v1/sessions/{name}/machine" -> Machines
    "/api/v1/triggers" <> _ -> Triggers
    "/api/v1/approvals" <> _
    | "/api/v1/approval-rules"
    | "/api/v1/policy-preview" -> Approvals
    "/api/v1/session-search" | "/api/v1/sessions" <> _ -> Conversations
    "/api/v1/people" <> _ | "/api/v1/sandbox" -> People
    "/api/v1/agent" <> _ | "/api/v1/written-agents" -> Agents
    "/api/v1/dictation" | "/api/v1/speech" | "/api/v1/audit" -> Voice
    _ -> Rest
  }
}

pub fn every_browser_session_operation_answers_as_described_test() -> Nil {
  walk(BrowserSession)
}

pub fn delegation_settings_answer_as_described_test() -> Nil {
  walk(DelegationSettings)
}

pub fn every_limit_operation_answers_as_described_test() -> Nil {
  walk(Limits)
}

pub fn every_quarantine_operation_answers_as_described_test() -> Nil {
  walk(Quarantine)
}

pub fn every_operation_on_memories_answers_as_described_test() -> Nil {
  walk(Memories)
}

pub fn model_purposes_answer_as_described_test() -> Nil {
  walk(ModelPurposes)
}

pub fn every_operation_on_a_team_board_answers_as_described_test() -> Nil {
  walk(TeamBoard)
}

pub fn every_operation_on_a_personal_board_answers_as_described_test() -> Nil {
  walk(PersonalBoard)
}

pub fn every_operation_on_team_profiles_answers_as_described_test() -> Nil {
  walk(TeamProfiles)
}

pub fn every_operation_on_teams_answers_as_described_test() -> Nil {
  walk(Teams)
}

pub fn every_operation_on_roles_and_accounts_answers_as_described_test() -> Nil {
  walk(Roles)
}

pub fn every_operation_on_skill_sharing_answers_as_described_test() -> Nil {
  walk(Sharing)
}

pub fn every_operation_on_skills_answers_as_described_test() -> Nil {
  walk(Skills)
}

pub fn every_operation_on_the_skill_curator_answers_as_described_test() -> Nil {
  walk(Curator)
}

pub fn every_operation_on_keys_answers_as_described_test() -> Nil {
  walk(Keys)
}

pub fn every_operation_on_machines_answers_as_described_test() -> Nil {
  walk(Machines)
}

pub fn every_operation_on_notifications_answers_as_described_test() -> Nil {
  walk(Notifications)
}

pub fn every_operation_on_triggers_answers_as_described_test() -> Nil {
  walk(Triggers)
}

pub fn every_operation_on_the_wiki_answers_as_described_test() -> Nil {
  walk(Wiki)
}

pub fn every_operation_on_approvals_answers_as_described_test() -> Nil {
  walk(Approvals)
}

pub fn every_operation_on_conversations_answers_as_described_test() -> Nil {
  walk(Conversations)
}

pub fn every_installation_operation_answers_as_described_test() -> Nil {
  walk(Installation)
}

pub fn every_other_operation_answers_as_described_test() -> Nil {
  walk(Rest)
}

pub fn every_operation_on_people_answers_as_described_test() -> Nil {
  walk(People)
}

pub fn every_operation_on_agents_answers_as_described_test() -> Nil {
  walk(Agents)
}

pub fn every_operation_on_voice_and_audit_answers_as_described_test() -> Nil {
  walk(Voice)
}

pub fn every_operation_on_places_of_work_answers_as_described_test() -> Nil {
  walk(Places)
}

fn walk(wanted: Area) -> Nil {
  let operations =
    openapi.documented_operations(openapi.document())
    |> list.filter(fn(of) { area(of.path) == wanted })
  assert operations != []
  use of <- list.each(operations)
  case wanted {
    BrowserSession -> openapi_browser_session_calls.session_operation(of)
    DelegationSettings -> openapi_autonomy_calls.autonomy_operation(of)
    Limits -> openapi_autonomy_calls.limit_operation(of)
    Quarantine -> openapi_agent_calls.quarantine(of)
    Memories -> openapi_memory_calls.memory_operation(of)
    TeamBoard | PersonalBoard ->
      case of.method, of.path {
        Get, "/api/v1/board" -> read_board(of)
        _, "/api/v1/teams/{team}/board/{task}/thread" ->
          openapi_thread_calls.thread_operation(of)
        _, _ -> openapi_board_calls.board_operation(of)
      }
    ModelPurposes -> openapi_board_calls.board_operation(of)
    Teams -> openapi_team_calls.team_operation(of)
    TeamProfiles -> openapi_team_profile_calls.run(of)
    Roles -> openapi_account_calls.account_operation(of)
    Sharing -> openapi_skill_sharing_calls.sharing_operation(of)
    Skills -> openapi_skill_calls.skill_operation(of)
    Curator -> openapi_curator_calls.curator_operation(of)
    Keys -> openapi_key_calls.key_operation(of)
    Machines -> openapi_machine_calls.machine_operation(of)
    Notifications -> openapi_webhook_calls.webhook_operation(of)
    Triggers -> openapi_trigger_calls.trigger_operation(of)
    Wiki -> openapi_wiki_calls.wiki_operation(of)
    Approvals -> openapi_approval_calls.approval_operation(of)
    Installation ->
      case of.path {
        "/api/v1/version" -> openapi_setup_calls.version(of)
        "/api/v1/setup/status" -> openapi_setup_calls.team_status(of)
        _ -> openapi_setup_calls.setup_operation(of)
      }
    Conversations | People | Agents | Voice | Places | Rest ->
      other_operation(of)
  }
}

fn other_operation(of: Operation) -> Nil {
  case of.method, of.path {
    _, "/api/v1/thread-destinations" <> _ ->
      openapi_thread_calls.thread_operation(of)
    _, "/api/v1/autonomy" <> _ | _, "/api/v1/sessions/{name}/autonomy" ->
      openapi_autonomy_calls.autonomy_operation(of)
    _, "/api/v1/sandbox-hosts" | _, "/api/v1/teams/{team}/sandbox-hosts" ->
      openapi_host_calls.host_operation(of)
    Delete, "/api/v1/people/{id}/content" -> openapi_erase_calls.person(of)
    Get, "/api/v1/sandbox" | Get, "/api/v1/people/{id}/sandbox" ->
      openapi_sandbox_calls.sandbox_operation(of)
    _, "/api/v1/people" <> _ -> openapi_people_calls.people_operation(of)
    Delete, "/api/v1/sessions/{name}/content" ->
      openapi_personal_calls.own_erasure(of)
    Post, "/api/v1/sessions/{name}/branch" -> {
      use database <- support.with_database
      let context = support.hub(database, None)
      let root = "/api/v1/sessions/"
      openapi_conversation_calls.branch(
        of,
        context,
        root <> support.fresh("branch"),
        root <> "missing-branch",
      )
    }
    Post, "/api/v1/session-search"
    | Get, "/api/v1/sessions"
    | Delete, "/api/v1/sessions/{name}"
    | Put, "/api/v1/sessions/{name}/title"
    -> openapi_conversation_calls.personal(of, openapi_personal_calls.foreign)
    _, "/api/v1/agents" -> openapi_browser_session_calls.agents(of)
    Get, "/api/v1/written-agents"
    | Get, "/api/v1/agent-parts"
    | Get, "/api/v1/agent-templates"
    -> openapi_agent_calls.agent_operation(of)
    Post, "/api/v1/dictation" -> openapi_dictation_calls.dictation_operation(of)
    Post, "/api/v1/speech" -> openapi_speech_calls.speech_operation(of)
    Get, "/api/v1/audit" -> openapi_audit_calls.audit_operation(of)
    Post, "/api/v1/sessions/{name}/messages" ->
      openapi_personal_calls.send_message(of)
    Delete, "/api/v1/sessions/{name}/messages/{sequence}"
    | Put, "/api/v1/sessions/{name}/queue"
    | Put, "/api/v1/sessions/{name}/settings"
    -> openapi_live_calls.personal(of)
    Get, "/api/v1/sessions/{name}" -> openapi_personal_calls.read_session(of)
    Post, "/api/v1/sessions/{name}/turns/{turn_id}/stop" ->
      openapi_personal_calls.stop_turn(of)
    _, "/api/v1/sessions/{name}/checkpoints" <> _ ->
      openapi_checkpoint_calls.own(of)
    Post, "/api/v1/sessions/{name}/undo"
    | Post, "/api/v1/sessions/{name}/retry"
    | Post, "/api/v1/sessions/{name}/compact"
    -> openapi_personal_calls.own_commands(of)
    Get, "/api/v1/sessions/{name}/turns/{turn_id}/approvals/{id}" ->
      openapi_card_calls.review_card(of)
    Post, "/api/v1/sessions/{name}/turns/{turn_id}/approvals/{id}" ->
      openapi_card_calls.answer_card(of)
    Post, "/api/v1/sessions/{name}/turns/{turn_id}/questions/{id}" ->
      openapi_question_calls.answer_question(of)
    _, "/api/v1/sessions/{name}/files" <> _ ->
      openapi_personal_calls.own_files(of)
    Get, "/api/v1/spend"
    | Get, "/api/v1/spend/report"
    | Get, "/api/v1/spend/outcomes"
    | Get, "/api/v1/limits"
    | Put, "/api/v1/limits/{kind}/{id}"
    -> openapi_account_calls.spend_operation(of)
    _, "/api/v1/connections" <> _ | Post, "/api/v1/login/accounts" ->
      openapi_connection_calls.connection_operation(of)
    _, "/api/v1/sign-ins" -> openapi_sign_in_calls.sign_in_operation(of)
    Get, "/api/v1/turns/{turn_id}/events" -> openapi_event_calls.read_events(of)
    Get, "/api/v1/turns/{turn_id}/steps" -> openapi_personal_calls.steps(of)
    _, "/api/v1/mcp-servers" <> _ | _, "/api/v1/mcp-server-drafts" <> _ ->
      openapi_mcp_server_calls.server_operation(of)
    _, "/api/v1/model-providers" <> _ ->
      openapi_provider_calls.provider_operation(of)
    _, "/api/v1/sign-in-settings"
    | _, "/api/v1/sign-in-providers" <> _
    | _, "/api/v1/directory-" <> _
    -> openapi_sign_in_settings_calls.settings_operation(of)
    _, path -> panic as { "no calls test for " <> path }
  }
}

fn read_board(of: Operation) -> Nil {
  use database <- support.with_database
  let context = support.hub(database, None)
  let turn = support.claimed(context, support.fresh("s"))
  let tool = fn(fields: List(#(String, String))) {
    let body = list.map(fields, fn(f) { #(f.0, json.string(f.1)) })
    let assert #(200, answer) =
      support.call(context, turn, turn.token, "tasks", support.fresh("k"), body)
    answer
  }
  // One open task, and a closed one that the list shows without its body.
  let title = support.fresh("Open")
  tool([#("action", "add"), #("title", title), #("body", "Text")])
  let added = tool([#("action", "add"), #("title", "Closed")])
  let assert Some(id) = openapi.get(openapi.parse(added), ["task", "id"])
  let assert openapi.Text(id) = id
  tool([#("action", "done"), #("task", id)])
  let board = openapi_calls.get("/api/v1/board")
  let shown = openapi_calls.expect(context, of, 200, board)
  assert string.contains(shown.1, title)
  let refused =
    openapi_calls.expect(context, of, 401, openapi_calls.without_token(board))
  use away <- broken.boards_away(context)
  let unavailable = openapi_calls.expect(away, of, 503, board)
  use defect <- broken.boards_defect(context)
  openapi_calls.covered(of, [
    shown,
    refused,
    unavailable,
    openapi_calls.expect(defect, of, 500, board),
  ])
}
