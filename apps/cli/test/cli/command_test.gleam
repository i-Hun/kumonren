import cli/command
import cli/machine_action
import gleam/option.{None, Some}
import gleam/result

pub fn the_setup_command_is_read_test() -> Nil {
  assert command.parse([
      "setup", "--non-interactive", "--provider", "compatible", "--url", "u",
      "--model", "m", "--chat", "none",
    ])
    == Ok(
      command.Setup(command.Wizard(
        interactive: False,
        provider: Some(command.Compatible),
        url: Some("u"),
        model: Some("m"),
        chat: Some(command.NoChat),
        chat_url: None,
      )),
    )
  assert command.parse(["setup", "--provider", "x"])
    == Error(command.WrongArguments("setup"))
  assert result.is_error(command.parse(["setup", "--key-value", "secret"]))
}

pub fn team_setup_takes_a_target_and_output_without_a_team_name_test() -> Nil {
  let assert Ok(_) =
    command.parse([
      "setup", "--team", "--target", "compose", "--output", "./team",
      "--non-interactive",
    ])
  assert command.parse([
      "setup",
      "--team",
      "--target",
      "unknown",
      "--output",
      "x",
    ])
    == Error(command.WrongArguments("setup"))
  assert command.parse(["setup", "--team", "--output", "x"])
    == Error(command.WrongArguments("setup"))
  assert command.parse(["setup", "--team", "--target", "helm"])
    == Error(command.WrongArguments("setup"))
  assert command.parse(["setup", "--output", "x"])
    == Error(command.WrongArguments("setup"))
}

pub fn setup_check_can_read_an_output_directory_or_the_signed_in_hub_test() -> Nil {
  let assert Ok(_) = command.parse(["setup", "check"])
  let assert Ok(_) = command.parse(["setup", "check", "--output", "./team"])
  assert command.parse(["setup", "check", "--team"])
    == Error(command.WrongArguments("setup"))
  assert command.parse(["setup", "check", "--model", "m"])
    == Error(command.WrongArguments("setup"))
}

pub fn setup_verify_requires_team_mode_without_a_key_or_output_directory_test() -> Nil {
  let url = "https://team.example.test"
  let assert Ok(_) = command.parse(["setup", "verify", "--team", url])
  assert command.parse(["setup", "verify", url])
    == Error(command.WrongArguments("setup"))
  assert command.parse(["setup", "verify", "--team", url, "--key"])
    == Error(command.WrongArguments("setup"))
  assert command.parse(["setup", "verify", "--team", url, "--output", "dir"])
    == Error(command.WrongArguments("setup"))
}

pub fn a_message_is_read_with_its_options_test() -> Nil {
  assert command.parse(["send", "orders", "Which", "are", "late?"])
    == Ok(command.Send(
      command.Place(None, "orders"),
      "Which are late?",
      None,
      None,
      None,
      command.Follow,
      command.Text,
    ))
  assert command.parse([
      "--json", "send", "orders", "--team", "ops", "--no-wait",
      "--idempotency-key", "k", "--", "--help",
    ])
    == Ok(command.Send(
      command.Place(Some("ops"), "orders"),
      "--help",
      None,
      Some("k"),
      None,
      command.NoWait,
      command.Json,
    ))
}

pub fn a_card_is_answered_by_its_id_and_digest_test() -> Nil {
  assert command.parse(["approve", "orders", "a1", "d1"])
    == Ok(command.Decide(
      command.Place(None, "orders"),
      "a1",
      "d1",
      command.Approve,
      command.Text,
    ))
  assert command.parse(["approve", "orders"])
    == Error(command.WrongArguments("approve"))
}

pub fn fullscreen_is_opt_in_and_is_only_for_chat_test() -> Nil {
  assert command.parse(["chat", "orders", "--team", "ops"])
    == Ok(command.Chat(Some("orders"), Some("ops"), None))
  assert command.parse([
      "chat",
      "--tui",
      "orders",
      "--team",
      "ops",
      "--model",
      "m",
    ])
    == Ok(command.Tui(Some("orders"), Some("ops"), Some("m")))
  assert command.parse(["list", "--tui"])
    == Error(command.WrongArguments("list"))
  assert command.parse(["chat", "--", "--tui"])
    == Ok(command.Chat(Some("--tui"), None, None))
}

pub fn an_editor_is_served_for_a_team_and_a_model_test() -> Nil {
  assert command.parse(["acp"]) == Ok(command.Acp(None, None))
  assert command.parse(["acp", "--team", "ops", "--model", "m"])
    == Ok(command.Acp(Some("ops"), Some("m")))
  assert command.parse(["acp", "now"]) == Error(command.WrongArguments("acp"))
}

pub fn machine_takes_only_the_hub_not_a_secret_or_default_decision_test() -> Nil {
  let url = "https://hub.example"
  assert command.parse(["machine", url])
    == Ok(command.Machine(machine_action.Terminal(url)))
  assert command.parse(["machine", "install", url])
    == Ok(command.Machine(machine_action.Install(url)))
  assert command.parse(["machine", "review"])
    == Ok(command.Machine(machine_action.Review))
  assert command.parse(["machine", "uninstall"])
    == Ok(command.Machine(machine_action.Uninstall))
  assert command.parse(["machine", "install"])
    == Error(command.WrongArguments("machine"))
  assert command.parse(["machine", url, "secret"])
    == Error(command.WrongArguments("machine"))
  assert command.parse(["machine", url, "--key"])
    == Error(command.WrongArguments("machine"))
  assert command.parse(["machine", url, "--yes"])
    == Error(command.UnknownOption("--yes"))
}

pub fn what_says_nothing_is_refused_test() -> Nil {
  assert command.parse(["dance"]) == Error(command.UnknownCommand("dance"))
  assert command.parse(["send", "a/b", "x"]) == Error(command.WrongName("a/b"))
  assert command.parse(["show", "a", "--team", "x y"])
    == Error(command.WrongName("x y"))
  assert command.parse(["show", "a", "--team"])
    == Error(command.MissingValue("--team"))
  assert command.parse(["show", "a", "--yes"])
    == Error(command.UnknownOption("--yes"))
  assert command.parse([]) == Ok(command.Help)
}

pub fn the_list_takes_a_cursor_test() -> Nil {
  assert command.parse(["list"])
    == Ok(command.Conversations(None, command.Text))
  assert command.parse(["list", "--cursor", "n1", "--json"])
    == Ok(command.Conversations(Some("n1"), command.Json))
  assert command.parse(["list", "--cursor"])
    == Error(command.MissingValue("--cursor"))
}
