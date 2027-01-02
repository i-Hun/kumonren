import mattermost
import mattermost/telegram/text.{Entity, Message}

const answer =
  "## Open\n**Done.** See [MR 42](https://git.example/42) and ![chart](https://img.example/c.png).\n```sh\nls **/x [a](https://b.example)\n```\nRun `a ** b`."

pub fn an_answer_reads_as_text_where_nothing_is_fetched_test() -> Nil {
  assert mattermost.shown(mattermost.on_slack, answer)
    == "*Open*\n*Done.* See MR 42 (https://git.example/42) and chart (https://img.example/c.png).\n```\nls **/x [a](https://b.example)\n```\nRun `a ** b`."
  assert mattermost.shown(mattermost.on_whatsapp, "**Yes**") == "*Yes*"
}

pub fn an_answer_stays_a_block_where_the_client_would_fetch_test() -> Nil {
  assert mattermost.shown(mattermost.on_mattermost, answer)
    == mattermost.code_block(mattermost.on_mattermost, answer)
  assert mattermost.shown(mattermost.on_teams, answer)
    == mattermost.code_block(mattermost.on_teams, answer)
}

pub fn an_answer_cannot_hide_an_address_on_discord_test() -> Nil {
  assert mattermost.shown(
      mattermost.on_discord,
      "## Open\n[here](<https://a.example>)\nx```\n[b](https://b.example)",
    )
    == "## Open\nhere (<https://a.example>)\nx```\nb (https://b.example)"
  assert mattermost.shown(mattermost.on_discord, "```\n[c](https://c.example)")
    == "```\n[c]\u{200B}(https://c.example)"
}

pub fn an_answer_names_nobody_on_telegram_test() -> Nil {
  let shown =
    mattermost.shown(
      mattermost.on_telegram,
      "@ann see **MR** and `@bob` at c@d.example",
    )
  assert text.messages(shown)
    == [
      Message("@\u{2060}ann see MR and @bob at c@d.example", [
        Entity("bold", 10, 2),
        Entity("code", 17, 4),
      ]),
    ]
}
