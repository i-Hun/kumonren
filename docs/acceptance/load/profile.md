# Load profile: a company of several thousand people

Issue #217. Written before the first run. A limit changes only in a commit that says why.

## The company

| | Load | Why |
|---|---|---|
| Registered people | 5,000 in 250 teams of 20 | "several thousand" |
| History | 100,000 paid requests of ended turns | some weeks of work |
| People online | 1,500 | 30 % in the busiest hour |
| Sign-ins | 25 a second until all are in | the start of a working day in one minute |
| Pages | each person online opens one every 60 s, and one after each answer | an answer arrives on the live stream |
| New turns | 7.5 a second for 10 minutes | a question of each person every 200 s |
| Simultaneous turns | about 80 | by the script a personal turn takes about 11 s and a team turn 7 s |
| Live streams | about 300 | eight readers of each team turn, one or two tabs of a person for a personal turn |
| Memory | every 2 s somebody writes a record and reads their list; every third record is shared with a team | a note now and then |
| Awake sandboxes | as many as simultaneous turns, about 80 | one for each person or team turn |

Half of the turns come from people signed in through the provider of the company, who
read the event stream of their turn with the session cookie of the browser. The other
half are conversations with a team agent through the public API with its token.

A scheduled page is timed from its due time through the `/app/` or `/app/c/…` shell,
the identity check and the agent list or conversation history. The shell is public;
the hub must refuse another person's request for the conversation itself. Messages
and stops use the browser's cookie and form key. After the live stream ends the reader
fetches the conversation again and checks the whole history, including the final answer,
against the stream and the stored turns. The runner does not time rendering or assets.

Both profiles pin eight workers per engine, not the installation default of sixteen.
The company profile uses 24 engines and the short profile three.

A personal turn asks the model six times: it adds a task to the board of the person,
runs one command in the sandbox, finds an MCP tool, reads its description, calls it
and answers. A team turn runs one command and answers. The answer comes as a stream of
about four seconds.

The first estimate, 150 simultaneous turns, was wrong: it took 20 s for each turn.

## Real and synthetic

Real: the hub, the engine and PostgreSQL from the Compose bundle, with processor and
memory limits. Synthetic: the people, the sign-in provider, the model provider and the
launcher. The synthetic launcher asks the hub for every sandbox operation as the real
one does, but starts no container. So the run measures what sandboxes cost the hub, not
what they cost a computer. Nothing is paid.

## Pass limits

In the steady ten minutes:

| | p95 | p99 |
|---|---|---|
| Page, message, stop | 300 ms | 1 s |
| Return from the sign-in provider | 1 s | 2 s |
| From an accepted message to a working engine | 2 s | 5 s |
| From a stored event to the reader of a live stream | 1 s | 2 s |
| A turn beyond the time of its model and command | 5 s | 10 s |

- Failed requests: at most 0.1 %. Failed turns: none.
- The hub may end the stream of a browser before the turn is over, and the browser goes on:
  at most 10 % of these streams. Of the streams of a program with the token: none.
- Each accepted message has exactly one turn and one answer, its own.
- Each request that reached the model provider has exactly one charge of the right
  size, no request reached it twice, and nothing stays reserved.
- No page, stream, board or sandbox shows anything of another person, and a direct
  request for a foreign conversation is refused.

## Above the limit

Three times the new turns for 60 seconds, and one engine is killed in that time.

- A page or message is served or refused with a clear `503` within 5 s at p99. No
  other error.
- Every accepted message is answered, and the correctness rules above hold.
- Within 5 minutes after the burst the wait for an engine is under its limit again.
  Nobody repairs anything.
