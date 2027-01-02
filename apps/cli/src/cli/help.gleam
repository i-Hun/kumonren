//// What `kumonren help` prints.

pub const text =
  "A client of a Kumonren hub for a terminal and for scripts. `kumonren` below is
`gleam run --` in apps/cli, the installed `kumonren-cli`, or the image of
deploy/app.Dockerfile with APP=cli.

  kumonren login URL [--key]           sign in: in the browser, or with a token or key
  kumonren logout
  kumonren machine HTTPS_URL < FILE    run commands of the agent on this machine
  kumonren machine install HTTPS_URL < FILE    the same, as a background service
  kumonren machine review              answer the questions of that service
  kumonren machine uninstall
  kumonren snapshot PROJECT            save a local tree and print its ID
  kumonren rollback PROJECT ID         restore it and keep the displaced tree
  kumonren chat [CONVERSATION]         line by line; latest, or new with --model
  kumonren chat --tui [CONVERSATION]   full-screen chat and cards; requires a terminal
  kumonren send CONVERSATION TEXT      send a message and show the reply as it comes
  kumonren follow CONVERSATION         follow the latest message not cancelled
  kumonren show CONVERSATION           the whole conversation
  kumonren list                        your conversations, the latest first
  kumonren stop CONVERSATION           stop what runs
  kumonren approve CONVERSATION CARD DIGEST    allow the call of a card, once
  kumonren deny CONVERSATION CARD DIGEST       refuse it
  kumonren answer CONVERSATION QUESTION TEXT   answer a question of the agent
  kumonren spend                       what you spent and your limit
  kumonren acp                         serve a code editor (Agent Client Protocol)
  kumonren setup                       connect a model and a chat, step by step
    [--non-interactive] [--provider openai|openrouter|anthropic|ollama|compatible|chatgpt]
    [--url U] [--model M] [--chat mattermost|slack|telegram|none] [--chat-url U]
  kumonren setup --team --target compose|helm --output DIR [--non-interactive]
                                       prepare a team deployment without a hub
  kumonren setup verify --team HTTPS_URL
                                       verify a deployed team's sign-in as administrator
  kumonren setup check [--output DIR]   read team setup status, without changes
  kumonren chatgpt DIR                 use your ChatGPT plan, on your own computer
  kumonren chatgpt logout DIR          end that sign-in and delete its tokens

Options
  --project PROJECT      send root AGENTS.md, @file:path and MCP @url:https://... requests
  --team NAME            ask the agent of this team
  --model NAME           the model of a new conversation, for `send`, `chat` and `acp`
  --cursor TEXT          the next page of `list`
  --json                 print the answers of the API, one JSON value a line
  --no-wait              send, and do not wait for the reply
  --idempotency-key KEY  a repeat of `send` with the same key stores nothing twice
  --                     what follows is text, also if it begins with --

For machine, redirect the one-line registration credential from a private file
or pipe. Use a POSIX terminal and a low-privilege account. Review the command,
type its fresh eight-digit hex code and press Enter. At the next prompt, type
yes and press Enter to run it once as /bin/sh -c in this directory.
This is NOT a sandbox. Output and exit status return to the hub and model.
An interruption cannot undo a command. Check the machine before asking again.
A policy file on the machine can ask about more: see docs/guide/machines.md.

PROJECT is an absolute local path. Stop other writers. Snapshot includes ignored
files except root .git. Only project sends use KUMONREN_SEND_HOOK, an optional
trusted executable outside PROJECT. See docs/guide/local-project.md.

A script needs no `login`: set KUMONREN_URL and KUMONREN_TOKEN (the local token or
a key). A key sends, reads and stops in its own conversations; it answers no card
and no question, lists no conversations and reads no spend.

`setup` takes no secret as an argument: it asks hidden, or reads KUMONREN_SETUP_KEY
(or OPENAI_API_KEY, OPENROUTER_API_KEY, ANTHROPIC_API_KEY), KUMONREN_MATTERMOST_TOKEN,
KUMONREN_SLACK_APP_TOKEN, KUMONREN_SLACK_BOT_TOKEN and KUMONREN_TELEGRAM_TOKEN.
A provider environment key is used only at that provider's HTTPS origin.
With --non-interactive a found key is used only when --provider names it.
For a hosted provider at another address, set KUMONREN_SETUP_KEY even when
running interactively.
For a model that is not connected yet it asks the prices in dollars per million
tokens, or reads KUMONREN_SETUP_INPUT_PRICE and KUMONREN_SETUP_OUTPUT_PRICE.
A price of 0 is only for a model at a private address, and spending limits count
nothing for a model that costs 0.

Team setup never applies a deployment. See docs/guide/team-setup.md for required
settings, per-secret _FILE inputs, and the exact startup and sign-in steps.

Exit codes
  0  done; after send and follow, the turn has an answer
  1  the hub refused, or answered in a way this client cannot read
  2  wrong usage
  3  the turn waits for your yes or your answer
  4  the turn failed
  5  the turn was stopped or the message was cancelled
  6  not signed in
  7  no answer from the hub; the request may still have been done"
