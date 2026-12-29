//// Where the browser of a person runs, and what seals the passwords of
//// websites: only with a launcher and the secret of the vault.

import gleam/option.{type Option, None, Some}
import hub/config.{type Config}
import mcp_hub

pub type Browser {
  Browser(url: String, token: String, vault: mcp_hub.Vault)
}

pub fn of(config: Config) -> Option(Browser) {
  case config.launcher, config.mcp {
    Some(launcher), Some(mcp) ->
      Some(Browser(launcher.url, launcher.token, mcp.vault))
    Some(_), None | None, _ -> None
  }
}
