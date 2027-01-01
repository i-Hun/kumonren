# pgo 0.20.0, patched

A copy of `src/` and `LICENSE` of [pgo](https://github.com/erleans/pgo) 0.20.0 with the source change of the upstream commit [42c09fc](https://github.com/erleans/pgo/commit/42c09fcb17cc968dcb901142372e8bc6efc261fe), "drop a holder whose connection died while a client held it" (#138). `gleam.toml` replaces `rebar.config` and `pgo.app.src`.

Why: without it the pool keeps handing out connections that the server closed while a caller held them, and the hub does not recover from a database outage.

Our own changes are marked `Kumonren`. The pool replaces a connection to a server that vanished without closing it: a ping waits five seconds and each step of a sign-in fifteen, not forever. What fails is closed. A pool keeps its password in a fun, so that a crash or supervisor report does not print it into the log.

Remove this directory, and the `pgo` line of `apps/hub/gleam.toml`, once a pgo release contains #138 and timeouts of the ping and the sign-in.
