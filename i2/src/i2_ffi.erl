-module(i2_ffi).
-export([spawn_unlinked/1, kill/1]).

spawn_unlinked(F) -> erlang:spawn(F).

kill(Pid) -> catch erlang:exit(Pid, kill), nil.
