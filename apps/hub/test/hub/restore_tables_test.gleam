//// A new table has to say what a restore does with it, so that no new kind of
//// access comes back with a backup unnoticed.

import gleam/dynamic/decode
import gleam/list
import gleam/string
import hub/support
import pog

/// `restored`, or a step that it calls, ends, closes or compares what these hold.
const handled =
  "
api_keys.program_key approvals.request autonomy.ceiling autonomy.person
autonomy.tool_rule autonomy.unasked_team browser.login directory.access_key erasure.tombstone
mattermost.account mattermost.delivered_post mattermost.destination
mattermost.hold mattermost.link_code mattermost.pending_card mattermost.post
mattermost.pushed_mention mattermost.restored mattermost.room
mattermost.telegram_recent mattermost.whatsapp_chat mcp_hub.person_key
mcp_hub.server memory.index_change memory.index_state memory.vector
people.background_grant people.browser_session people.person
people.sign_in_provider rights.role_change sessions.machine sessions.message
sessions.sandbox_operation sessions.turn skill_hub.access
skill_hub.agent_quarantine skill_hub.agent_retirement skill_hub.withheld_key
tasks.claim tasks.notice tasks.task triggers.trigger triggers.wake
webhooks.address wiki.project_link wiki.withdrawn
approvals.rule egress.list memory.deleted_record memory.record models.provider
usage.cap
"

/// These come back as they were: content, records, counters, and settings that
/// docs/BACKUP.md tells the operator to check. Of these,
/// mcp_hub.server_key and installation.setting hold keys that the hub uses, and
/// the bots of installation.setting answer again. None lets somebody sign in.
const as_it_was =
  "
agent_distribution.installation api_keys.owner_minute api_keys.session
approvals.card_scope approvals.private_pending approvals.send audit.action
audit.event audit.forwarding audit.late_event audit.turn_counter
audit.turn_export autonomy.change autonomy.conversation autonomy.difference
delegation.attempt delegation.command delegation.consultation delegation.part
delegation.split directory.entry directory.membership directory.settings
directory.team_group files.file history.event history.text_part
history.turn images.image installation.setting installation.state
instructions.version jobs.leadership jobs.oban_jobs jobs.oban_peers
mattermost.channel mattermost.imported_account mattermost.pass
mattermost.sharing mattermost.teams_conversation mattermost.thread
mcp_calls.call mcp_calls.step mcp_hub.document mcp_hub.document_read
mcp_hub.person_left mcp_hub.server_key 
models.answer models.cooldown models.park models.refused_send
models.route_skip objects.stray people.used_attempt public.schema_migration
questions.question registry.resource registry.resource_label
registry.resource_version rights.scope rights.session rights.team_profile
sessions.answer sessions.branch_request sessions.claim_request
sessions.machine_call sessions.machine_choice sessions.script_mailbox
sessions.session sessions.summary sessions.turn_dispatch skill_hub.archive
skill_hub.card skill_hub.chosen_agent skill_hub.curator_exclusion
skill_hub.curator_run skill_hub.curator_setting skill_hub.package
skill_hub.package_skill skill_hub.proposal skill_hub.skill_use
tasks.board_model tasks.board_plan tasks.board_request tasks.card_disk
tasks.change_request tasks.command_result tasks.comment tasks.cycle
tasks.handed tasks.link tasks.model_pin tasks.origin tasks.plan
tasks.plan_card tasks.purpose_backup tasks.purpose_model tasks.reorder_request
tasks.stopped_attempt tasks.thread_delivery tasks.thread_run tasks.tried
triggers.conversation_loop triggers.manual_run triggers.run usage.budget
usage.charge usage.model_operation usage.reservation usage.share
usage.share_total usage.turn webhooks.notice wiki.contribution wiki.evidence
wiki.page wiki.source wiki.source_item wiki.statement wiki.switch wiki.version
wiki.veto
"

fn names(text: String) -> List(String) {
  string.replace(text, "\n", " ")
  |> string.split(" ")
  |> list.filter(fn(name) { name != "" })
}

pub fn every_table_says_what_a_restore_does_with_it_test() -> Nil {
  use database <- support.with_database
  let assert Ok(found) =
    pog.query(
      "select table_schema || '.' || table_name from information_schema.tables
       where table_type = 'BASE TABLE'
         and table_schema not in ('pg_catalog', 'information_schema')",
    )
    |> pog.returning(decode.at([0], decode.string))
    |> pog.execute(database)
  let known = list.append(names(handled), names(as_it_was))
  let sorted = list.sort(_, string.compare)
  assert sorted(found.rows) == sorted(known)
}
