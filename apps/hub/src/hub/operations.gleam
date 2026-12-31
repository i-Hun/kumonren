//// The routes of modules that name their own, for `hub/public_api`.

import gleam/http.{type Method}
import gleam/list
import hub/account_api
import hub/autonomy_waiting
import hub/ceiling_api
import hub/context.{type Context}
import hub/providers_api
import hub/sandbox_diagnostics_api
import hub/setup/api as setup_api
import hub/setup/status as setup_status
import hub/setup/updates
import hub/sign_in_settings_api
import hub/sign_ins_api
import hub/skill_curator_api
import people.{type Person}
import wisp.{type Request, type Response}

pub fn all() -> List(
  #(
    Method,
    List(String),
    fn(Request, Context, Person, List(String)) -> Response,
  ),
) {
  list.flatten([
    account_api.chat_operations(),
    autonomy_waiting.and_settings(),
    ceiling_api.operations(),
    skill_curator_api.operations(),
    sign_ins_api.operations(),
    setup_api.operations(),
    setup_status.operations(),
    providers_api.operations(),
    sign_in_settings_api.operations(),
    updates.operations(),
    sandbox_diagnostics_api.routes(),
  ])
}
