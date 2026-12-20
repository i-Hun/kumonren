-module(loop_ffi).
-behaviour(gen_server).
-export([start/1, stop/1, turn/4, live/1, code/0, crash/0, init/1, handle_call/3, handle_cast/2, handle_info/2]).

start(Code) -> {ok, Hub} = gen_server:start(?MODULE, Code, []), Hub.
stop(Hub) -> gen_server:stop(Hub), nil.
now_ms() -> erlang:monotonic_time(millisecond).
turn(Hub, Access, Model, Ms) ->
    gen_server:call(Hub, {Access, Model, now_ms() + Ms}, infinity).
init(Code) -> {ok, Code}.
handle_cast(_, Code) -> {noreply, Code}.
handle_info(_, Code) -> {noreply, Code}.
pid(P) -> list_to_binary(pid_to_list(P)).

handle_call({Access, Model, End}, _, Code) ->
    Now = now_ms(),
    Report = case otp_loop:permit(Access, <<"READ atlas">>) of
        false -> {report, pid(self()), <<"-">>, 0, {error, denied}};
        true when Now >= End -> {report, pid(self()), <<"-">>, 0, {error, timeout}};
        true ->
            Hub = self(),
            Ref = make_ref(),
            {P, Mon} = spawn_monitor(fun() ->
                Read = fun(Call) ->
                    Hub ! {Ref, read, Call},
                    receive {Ref, Result} -> Result end
                end,
                Hub ! {Ref, done, otp_loop:engine(Model, Read)}
            end),
            {N, Outcome} = await(P, Mon, Ref, Access, Code, End, 0),
            {report, pid(Hub), pid(P), N, Outcome}
    end,
    {reply, Report, Code}.

await(P, Mon, Ref, Access, Code, End, N) ->
    receive
        {Ref, read, Call} when N =:= 0 ->
            case {now_ms() < End, otp_loop:permit(Access, Call)} of
                {false, _} -> expire(P, Mon, N);
                {true, false} -> P ! {Ref, {error, invalid}},
                    await(P, Mon, Ref, Access, Code, End, N);
                {true, true} ->
                    io:format("hub=~p tool=~p result=~p~n", [self(), Call, Code]),
                    P ! {Ref, {ok, Code}},
                    await(P, Mon, Ref, Access, Code, End, 1)
            end;
        {Ref, done, Result} ->
            demonitor(Mon, [flush]),
            case now_ms() < End of true -> {N, Result}; false -> {N, {error, timeout}} end;
        {'DOWN', Mon, process, P, _} -> {N, {error, down}}
    after max(0, End - now_ms()) -> expire(P, Mon, N)
    end.

expire(P, Mon, N) ->
    exit(P, kill),
    receive {'DOWN', Mon, process, P, _} -> {N, {error, timeout}} end.

code() -> integer_to_binary(100000 + rand:uniform(899999)).
crash() -> exit(injected_engine_failure).

live(Context) ->
    {ok, _} = application:ensure_all_started(inets),
    Initial = [#{role => <<"system">>, content => <<"You are a tool-using assistant. Never guess. If you see a tool result, reply only FINAL <digits> using the exact digits from the result. Otherwise you must call the release lookup tool by writing exactly this line:\nREAD atlas">>},
               #{role => <<"user">>, content => <<"What is the release code for atlas?">>}],
    Messages = case Context of
        question -> Initial;
        {observed, Call, Code} -> Initial ++ [#{role => <<"assistant">>, content => Call},
            #{role => <<"user">>, content => <<"Tool result: ", Code/binary>>}]
    end,
    io:format("engine=~p context=~p~n", [self(), Messages]),
    Body = iolist_to_binary(json:encode(#{model => <<"local">>, messages => Messages,
                                         temperature => 0, max_tokens => 40})),
    Req = {"http://127.0.0.1:18973/v1/chat/completions", [], "application/json", Body},
    try
        {ok, {{_, 200, _}, _, Data}} = httpc:request(post, Req,
            [{timeout, 10000}, {autoredirect, false}], [{body_format, binary}]),
        #{<<"choices">> := [#{<<"finish_reason">> := <<"stop">>, <<"message">> := #{<<"content">> := Text}}]} = json:decode(Data),
        true = is_binary(Text),
        io:format("model=~p~n", [Text]),
        {ok, Text}
    catch _:_ -> {error, unavailable} end.
