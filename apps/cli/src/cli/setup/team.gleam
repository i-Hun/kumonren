//// The team mode of `setup`: validate inputs without a hub, then write a plan.

import cli/command.{type Target, type Wizard}
import cli/exit
import cli/setup/team_chat
import cli/setup/team_input.{type Inputs, type Problem, Invalid, Unreadable}
import cli/setup/team_output
import cli/setup/team_probe
import cli/setup/team_settings
import cli/setup/team_status.{Status}
import ffi
import gleam/bit_array
import gleam/option.{type Option, None, Some}
import gleam/result
import simplifile

pub fn run(
  input: Inputs,
  target: Target,
  output: String,
  wizard: Wizard,
) -> exit.Code {
  case prepare(input, target, output, wizard) {
    Ok(status) -> {
      input.terminal.say(
        "Deployment inputs written. No services or cluster resources were changed.",
      )
      input.terminal.say(
        "Review the inputs and follow the team startup steps in docs/guide/team-setup.md.",
      )
      team_status.show(input.terminal, status)
      exit.Success
    }
    Error(failure) -> {
      input.terminal.say(team_input.describe(failure))
      case failure {
        team_input.ProbeFailed(_) -> exit.Refused
        team_input.Missing(_)
        | team_input.Invalid(_)
        | team_input.SecretConflict(_)
        | team_input.Unreadable(_)
        | team_input.OutputRefused
        | team_input.BadStatus -> exit.Usage
      }
    }
  }
}

fn prepare(
  input: Inputs,
  target: Target,
  output: String,
  wizard: Wizard,
) -> Result(team_status.Status, Problem) {
  use directory <- result.try(team_output.absolute(output))
  use company <- result.try(team_settings.company(input))
  use model <- result.try(team_settings.model(input, wizard))
  use #(chat, chat_skipped) <- result.try(team_chat.settings(input, wizard))
  use deployment <- result.try(team_output.deployment(input, target))
  use #(trust, pem) <- result.try(authorities(input))
  use probe_public <- result.try(
    team_input.selection(
      input,
      "KUMONREN_SETUP_PUBLIC_PROBE",
      "Connect to the public HTTPS address now to check DNS and TLS? (yes or no) [no]",
      "no",
      ["yes", "no"],
    ),
  )
  use public_skipped <- result.try(case probe_public {
    "yes" ->
      team_probe.public_address(trust, company.url) |> result.replace(None)
    _ -> Ok(Some("public_address"))
  })
  input.terminal.say("Checking OpenID Connect discovery...")
  use Nil <- result.try(team_probe.issuer(trust, company.issuer))
  use model_settings <- result.try(team_settings.check_model(
    input,
    wizard,
    model,
    trust,
  ))
  let status =
    Status(skipped: option.values([chat_skipped, public_skipped]), not_checked: [
      "sign_in",
    ])
  use Nil <- result.map(team_output.write(
    directory,
    deployment,
    company.settings,
    model_settings,
    chat,
    [#("KUMONREN_MODEL_KEY", model.key), ..company.secrets],
    pem,
    status,
  ))
  status
}

fn authorities(
  input: Inputs,
) -> Result(#(ffi.Authorities, Option(String)), Problem) {
  let name = "KUMONREN_CA_FILE"
  case
    team_input.text(
      input,
      name,
      "Optional private CA bundle in PEM (Enter for system trust)",
      "",
    )
  {
    "" -> Ok(#(ffi.trust.system, None))
    path -> {
      use pem <- result.try(
        simplifile.read(path) |> result.replace_error(Unreadable(name)),
      )
      use trust <- result.map(
        ffi.trust.from_pem(bit_array.from_string(pem))
        |> result.replace_error(Invalid(name)),
      )
      #(trust, Some(pem))
    }
  }
}
