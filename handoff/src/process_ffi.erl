-module(process_ffi).
-export([env/1, pid/0, halt/1, put_env/2, run_worker/1, monotonic_ms/0]).

env(Name) ->
    case os:getenv(binary_to_list(Name)) of
        false -> <<>>;
        Value -> list_to_binary(Value)
    end.

pid() -> list_to_binary(os:getpid()).

halt(Code) -> erlang:halt(Code).
put_env(Name, Value) ->
    os:putenv(binary_to_list(Name), binary_to_list(Value)),
    nil.

monotonic_ms() -> erlang:monotonic_time(millisecond).

run_worker(Mode) when Mode =:= <<"crash">>; Mode =:= <<"recover">>;
                    Mode =:= <<"crash_admission">>;
                    Mode =:= <<"reviewer_after_restart">> ->
    Crash = case Mode of
        <<"crash">> -> "HANDOFF_CRASH_AFTER_COMMIT=1 ";
        <<"crash_admission">> -> "HANDOFF_CRASH_AFTER_ADMIT=1 ";
        _ -> ""
    end,
    Raw = ["HANDOFF_WORKER_MODE=", binary_to_list(Mode), " ", Crash,
           "erl -pa build/dev/erlang/*/ebin -noshell -s worker main"],
    Cmd = binary_to_list(iolist_to_binary(Raw)),
    P = open_port({spawn_executable, "/bin/sh"},
        [binary, {line, 1048576}, exit_status, stderr_to_stdout,
         {args, ["-c", Cmd]}]),
    collect(P, [], Mode);
run_worker(Mode) ->
    {worker_result, Mode, 2, <<"invalid worker mode">>}.

collect(P, Acc, Mode) ->
    receive
        {P, {data, {eol, Line}}} -> collect(P, [Line | Acc], Mode);
        {P, {data, Partial}} -> collect(P, [Partial | Acc], Mode);
        {P, {exit_status, Code}} ->
            Output = iolist_to_binary(lists:join(<<"\n">>, lists:reverse(Acc))),
            {worker_result, Mode, Code, Output}
    after 120000 ->
        catch port_close(P),
        {worker_result, Mode, 124, <<"worker timeout">>}
    end.
