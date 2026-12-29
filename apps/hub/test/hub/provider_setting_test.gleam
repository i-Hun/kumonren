//// A model paid by the plan of a person needs an installation of one person.

import gleam/dict
import gleam/list
import gleam/option
import hub/company.{Invalid}
import hub/model_setting
import hub/provider_setting

fn refused(more: List(#(String, String))) -> Bool {
  let settings =
    dict.from_list([
      #("KUMONREN_MODEL_URL", "http://127.0.0.1:1/v1"),
      #("KUMONREN_MODEL_KEY", "key"),
      ..more
    ])
  let read =
    provider_setting.read(
      fn(name) { dict.get(settings, name) |> option.from_result },
      [],
      5,
    )
  case read {
    Error(failure) -> {
      assert failure == Invalid("KUMONREN_PLAN_MODELS")
      True
    }
    Ok(_) -> False
  }
}

pub fn a_plan_is_refused_where_other_people_give_work_test() -> Nil {
  let plan = #("KUMONREN_PLAN_MODELS", "chatgpt")
  assert !refused([plan])
  // Every installation has it: deploy/compose/secrets.sh makes it.
  assert !refused([plan, #("KUMONREN_WEBHOOK_SECRET", "set")])
  use name <- list.each([
    "KUMONREN_OIDC_ISSUER", "KUMONREN_MATTERMOST_URL",
    "KUMONREN_SLACK_APP_TOKEN", "KUMONREN_TELEGRAM_TOKEN",
    "KUMONREN_DISCORD_TOKEN", "KUMONREN_TEAMS_APP_ID", "KUMONREN_WHATSAPP_TOKEN",
  ])
  assert refused([plan, #(name, "set")])
  assert !refused([#(name, "set")])
  assert !refused([#("KUMONREN_PLAN_MODELS", ""), #(name, "set")])
}

/// The plan and the other channels are of the installation, not of one model.
pub fn an_added_model_reads_the_plan_of_the_installation_test() -> Nil {
  let settings =
    dict.from_list([
      #("KUMONREN_GPT_MODEL", "chatgpt"),
      #("KUMONREN_GPT_MODEL_PROFILE", "free"),
      #("KUMONREN_GPT_MODEL_URL", "http://127.0.0.1:1/v1"),
      #("KUMONREN_GPT_MODEL_KEY", "key"),
      #("KUMONREN_GPT_MODEL_TIMEOUT_SECONDS", "5"),
      #("KUMONREN_GPT_PRICE_VERSION", "v1"),
      #("KUMONREN_GPT_INPUT_PRICE", "1"),
      #("KUMONREN_GPT_OUTPUT_PRICE", "1"),
      #("KUMONREN_GPT_MAX_OUTPUT_TOKENS", "1000"),
      #("KUMONREN_GPT_CONTEXT_TOKENS", "100000"),
      #("KUMONREN_GPT_TURN_LIMIT_MICRO", "1000"),
      #("KUMONREN_GPT_TURN_REQUEST_LIMIT", "10"),
      #("KUMONREN_PLAN_MODELS", "chatgpt"),
      #("KUMONREN_TELEGRAM_TOKEN", "set"),
    ])
  let added =
    model_setting.additional(
      fn(name) { dict.get(settings, name) |> option.from_result },
      "KUMONREN_GPT_",
      [],
    )
  case added {
    Error(failure) -> {
      assert failure == Invalid("KUMONREN_PLAN_MODELS")
      Nil
    }
    Ok(_) -> panic as "the plan of the installation was not read"
  }
}
