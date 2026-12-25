//// What `kumoren help` prints.

pub const text =
  "A client of a Kumoren hub for a terminal and for scripts. `kumoren` below is
`gleam run --` in apps/cli, or the image of deploy/app.Dockerfile with APP=cli.

  kumoren login URL [--key]           sign in: in the browser, or with a token or key
  kumoren logout
  kumoren send CONVERSATION TEXT      send a message and show the reply as it comes
  kumoren follow CONVERSATION         show the turn of the latest message
  kumoren show CONVERSATION           the whole conversation
  kumoren list                        your conversations, the latest first
  kumoren stop CONVERSATION           stop what runs
  kumoren approve CONVERSATION CARD DIGEST    allow the call of a card, once
  kumoren deny CONVERSATION CARD DIGEST       refuse it
  kumoren answer CONVERSATION QUESTION TEXT   answer a question of the agent
  kumoren spend                       what you spent and your limit

Options
  --team NAME            ask the agent of this team
  --cursor TEXT          the next page of `list`
  --json                 print the answers of the API, one JSON value a line
  --no-wait              send, and do not wait for the reply
  --idempotency-key KEY  a repeat of `send` with the same key stores nothing twice
  --                     what follows is text, also if it begins with --

A script needs no `login`: set KUMOREN_URL and KUMOREN_TOKEN (the local token or
a key). A key sends, reads and stops in its own conversations; it answers no card
and no question, lists no conversations and reads no spend.

Exit codes
  0  done; after send and follow, the turn has an answer
  1  the hub refused, or answered in a way this client cannot read
  2  wrong usage
  3  the turn waits for your yes or your answer
  4  the turn failed
  5  the turn was stopped
  6  not signed in
  7  no answer from the hub; the request may still have been done"
