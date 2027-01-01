import gleam/dict
import gleam/erlang/process
import gleam/list
import gleam/option.{None, Some}
import hub/config
import hub/setup/environment
import hub/setup_support
import hub/traces/settings as traces_settings

const generic_receiver = "https://collector.example.test/v1/traces"

const langfuse = [
  #("KUMONREN_LANGFUSE_URL", "https://langfuse.example.test"),
  #("KUMONREN_LANGFUSE_PUBLIC_KEY", "pk-vault"),
  #("KUMONREN_LANGFUSE_SECRET_KEY", "sk-vault"),
]

const model_and_chat = [
  #("KUMONREN_MODEL", "vault-model"),
  #("KUMONREN_MATTERMOST_URL", "https://chat.example.test"),
  #("KUMONREN_MATTERMOST_TOKEN", "vault-chat-token"),
]

const generic = [#("KUMONREN_TRACES_URL", generic_receiver)]

pub fn generic_environment_retains_the_personal_model_and_chat_test() -> Nil {
  let marks = process.new_subject()
  let mark = fn() { process.send(marks, Nil) }
  let raw = setup_support.settings()
  let stored = dict.from_list(list.append(model_and_chat, langfuse))
  let generic_env = environment.over(dict.from_list(generic), raw)
  let assert Ok(generic_with_vault) =
    environment.use_stored(generic_env, stored, mark)
  assert generic_with_vault.model == "vault-model"
  assert generic_with_vault.chats != []
  let generic_traces =
    Some(traces_settings.Settings(
      generic_receiver,
      traces_settings.TextsLeftOut,
    ))
  assert generic_with_vault.traces == generic_traces
  assert process.receive(marks, 0) == Ok(Nil)

  // Removing the generic setting restores a stored Langfuse installation.
  let assert Ok(restored) = environment.use_stored(raw, stored, mark)
  assert config.langfuse_destination(restored) != None
  assert process.receive(marks, 0) == Ok(Nil)

  // Disable masks inherited Langfuse values with or without a generic receiver.
  let blank = list.map(langfuse, fn(entry) { #(entry.0, "") })
  let disabled = dict.from_list(list.append(model_and_chat, blank))
  use #(base, traces) <- list.each([
    #(raw, None),
    #(generic_env, generic_traces),
  ])
  let inherited = environment.over(dict.from_list(langfuse), base)
  let assert Ok(after_disable) =
    environment.use_stored(inherited, disabled, mark)
  assert after_disable.model == "vault-model"
  assert after_disable.chats == generic_with_vault.chats
  assert after_disable.traces == traces
  assert process.receive(marks, 0) == Ok(Nil)
}

pub fn raw_destinations_still_conflict_without_a_personal_disable_test() -> Nil {
  let both =
    environment.over(
      dict.from_list(list.append(generic, langfuse)),
      setup_support.settings(),
    )
  let assert Error(config.TraceDestinationConflict) = config.read(both)
  let mark = fn() { panic as "an invalid revision must not be applied" }
  let assert Error(config.TraceDestinationConflict) =
    environment.use_stored(both, dict.from_list(langfuse), mark)
  Nil
}

pub fn personal_trace_precedence_does_not_accept_other_invalid_settings_test() -> Nil {
  let generic_env =
    environment.over(dict.from_list(generic), setup_support.settings())
  let mark = fn() { panic as "an invalid revision must not be applied" }
  let invalid =
    dict.from_list([
      #("KUMONREN_MODEL_URL", "not a URL"),
      #("KUMONREN_MODEL_KEY", "typed"),
      ..langfuse
    ])
  let assert Ok(fallback) = environment.use_stored(generic_env, invalid, mark)
  let assert Ok(raw) = config.read(generic_env)
  assert fallback.model == raw.model
  assert fallback.traces == raw.traces
  assert fallback.chats == []

  let bad_generic =
    environment.over(
      dict.from_list([#("KUMONREN_TRACES_URL", "not a URL")]),
      setup_support.settings(),
    )
  let assert Error(config.Invalid("KUMONREN_TRACES_URL")) =
    environment.use_stored(bad_generic, dict.from_list(langfuse), mark)
  Nil
}
