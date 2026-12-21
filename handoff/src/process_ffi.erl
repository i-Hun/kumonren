-module(process_ffi).
-export([env/1, pid/0, halt/1, put_env/2, run_worker/1, monotonic_ms/0,
         point/1, start_worker/2, wait_paused/2, kill9/2, release/1,
         await_worker/1, sleep_ms/1]).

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
                    Mode =:= <<"reviewer_after_restart">>;
                    Mode =:= <<"deliver_token">> ->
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

%% Deterministic pause points for the crash/restart tests. The worker writes
%% "<point> <os_pid>" into HANDOFF_PAUSE_DIR/paused and blocks until the parent
%% creates HANDOFF_PAUSE_DIR/release (or is killed -9 between the two).
point(Point) ->
    case os:getenv("HANDOFF_PAUSE_AT") of
        false -> nil;
        "" -> nil;
        Wanted ->
            case list_to_binary(Wanted) =:= Point of
                true -> pause_at(Point);
                false -> nil
            end
    end.

pause_at(Point) ->
    case os:getenv("HANDOFF_PAUSE_DIR") of
        false -> nil;
        "" -> nil;
        Dir ->
            Marker = filename:join(Dir, "paused"),
            Release = filename:join(Dir, "release"),
            Pid = list_to_binary(os:getpid()),
            _ = file:write_file(Marker, <<Point/binary, " ", Pid/binary>>),
            pause_wait(Release, 180000),
            nil
    end.

pause_wait(_Release, N) when N =< 0 -> timeout;
pause_wait(Release, N) ->
    case filelib:is_file(Release) of
        true -> ok;
        false -> timer:sleep(20), pause_wait(Release, N - 20)
    end.

start_worker(Mode, Point) when is_binary(Mode), is_binary(Point) ->
    Base = case os:getenv("TMPDIR") of
        false -> "/tmp";
        "" -> "/tmp";
        T -> T
    end,
    Dir = filename:join(Base, "handoff-pause-" ++ os:getpid() ++ "-"
                        ++ integer_to_list(erlang:unique_integer([positive]))),
    ok = filelib:ensure_dir(filename:join(Dir, "x")),
    PointEnv = case Point of
        <<>> -> "";
        _ -> "HANDOFF_PAUSE_AT=" ++ binary_to_list(Point) ++ " "
    end,
    Cmd = "HANDOFF_WORKER_MODE=" ++ binary_to_list(Mode) ++ " "
          ++ "HANDOFF_PAUSE_DIR=" ++ Dir ++ " " ++ PointEnv
          ++ "erl -pa build/dev/erlang/*/ebin -noshell -s worker main",
    Collector = spawn(fun() -> worker_collect(Mode, Dir, Cmd) end),
    {worker_handle, Collector, list_to_binary(Dir)};
start_worker(_Mode, _Point) ->
    erlang:error(badarg).

worker_collect(Mode, Dir, Cmd) ->
    P = open_port({spawn_executable, "/bin/sh"},
        [binary, {line, 1048576}, exit_status, stderr_to_stdout,
         {args, ["-c", Cmd]}]),
    worker_collect_loop(P, Mode, Dir, []).

worker_collect_loop(P, Mode, Dir, Acc) ->
    receive
        {P, {data, {eol, Line}}} ->
            worker_collect_loop(P, Mode, Dir, [Line | Acc]);
        {P, {data, Partial}} ->
            worker_collect_loop(P, Mode, Dir, [Partial | Acc]);
        {P, {exit_status, Code}} ->
            worker_finished(Mode, Dir, Acc, Code);
        {await, From} ->
            worker_await(P, Mode, Dir, Acc, From)
    end.

worker_finished(Mode, Dir, Acc, Code) ->
    Output = iolist_to_binary(lists:join(<<"\n">>, lists:reverse(Acc))),
    receive
        {await, From} ->
            From ! {worker_result, Mode, Code, Output},
            cleanup_dir(Dir)
    after 60000 ->
        cleanup_dir(Dir)
    end.

worker_await(P, Mode, Dir, Acc, From) ->
    receive
        {P, {data, {eol, Line}}} -> worker_await(P, Mode, Dir, [Line | Acc], From);
        {P, {data, Partial}} -> worker_await(P, Mode, Dir, [Partial | Acc], From);
        {P, {exit_status, Code}} ->
            Output = iolist_to_binary(lists:join(<<"\n">>, lists:reverse(Acc))),
            From ! {worker_result, Mode, Code, Output},
            cleanup_dir(Dir)
    after 120000 ->
        catch port_close(P),
        From ! {worker_result, Mode, 124, <<"worker timeout">>},
        cleanup_dir(Dir)
    end.

cleanup_dir(Dir) ->
    catch file:del_dir_r(Dir),
    ok.

wait_paused({worker_handle, _Collector, DirBin}, TimeoutMs) ->
    Path = filename:join(binary_to_list(DirBin), "paused"),
    wait_paused_file(Path, max(0, TimeoutMs div 10)).

wait_paused_file(_Path, 0) -> {error, <<"timeout">>};
wait_paused_file(Path, N) ->
    case file:read_file(Path) of
        {ok, Bin} ->
            case binary:split(string:trim(Bin), <<" ">>, [global]) of
                [Point, Pid] when byte_size(Point) > 0, byte_size(Pid) > 0 ->
                    {ok, {paused, Point, Pid}};
                _ -> timer:sleep(10), wait_paused_file(Path, N - 1)
            end;
        {error, _} ->
            timer:sleep(10),
            wait_paused_file(Path, N - 1)
    end.

kill9({worker_handle, _Collector, _Dir}, OsPid) when is_binary(OsPid) ->
    PidStr = binary_to_list(OsPid),
    case PidStr =/= "" andalso lists:all(fun(C) -> C >= $0 andalso C =< $9 end, PidStr) of
        true -> _ = os:cmd("/bin/kill -9 " ++ PidStr), nil;
        false -> nil
    end;
kill9(_, _) ->
    nil.

release({worker_handle, _Collector, DirBin}) ->
    _ = file:write_file(filename:join(binary_to_list(DirBin), "release"), <<"1">>),
    nil;
release(_) ->
    nil.

await_worker({worker_handle, Collector, _Dir}) ->
    Collector ! {await, self()},
    receive
        {worker_result, Mode, Code, Output} -> {worker_result, Mode, Code, Output}
    after 125000 ->
        {worker_result, <<"unknown">>, 124, <<"await timeout">>}
    end;
await_worker(_) ->
    {worker_result, <<"unknown">>, 124, <<"invalid handle">>}.

sleep_ms(Ms) ->
    timer:sleep(Ms),
    nil.
