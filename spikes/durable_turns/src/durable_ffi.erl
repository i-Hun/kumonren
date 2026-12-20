-module(durable_ffi).
-behaviour(gen_server).
-export([start/0, submit/4, await/1, pending/1, held/1, release/1, kill/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, query/1]).

start() ->
    {ok, Hub} = gen_server:start(?MODULE, [], []),
    io:format("Hub ~p~n", [Hub]), Hub.

submit(Hub, Caller, Request, Mode) ->
    gen_server:call(Hub, {Caller, Request, Mode}).

init([]) -> {ok, #{}}.
handle_call(engines, _, Engines) -> {reply, maps:values(Engines), Engines};
handle_call({User, {request, User, Agent, _, _} = Req, Mode}, {Client, _}, Engines) ->
    Key = {User, Agent},
    Engine = case maps:find(Key, Engines) of
        error -> spawn_link(fun engine/0);
        {ok, Pid} -> Pid
    end,
    Ticket = {Engine, make_ref()},
    Engine ! {Client, Ticket, Req, Mode},
    {reply, {ok, Ticket}, Engines#{Key => Engine}};
handle_call(_, _, Engines) -> {reply, {error, denied}, Engines}.
handle_cast(_, S) -> {noreply, S}.
handle_info(_, S) -> {noreply, S}.

engine() ->
    receive {Client, Ticket, Req, Mode} ->
        Barrier = fun() ->
            io:format("held ~p ~p ~p~n", [self(), Mode, Req]),
            Client ! {held, Ticket},
            receive {release, Ticket} -> ok after 15000 -> error(stalled) end
        end,
        Reply = transact(Req, Mode, Barrier),
        case Mode of lost -> Barrier(); _ -> ok end,
        io:format("reply ~p ~p ~p~n", [self(), Req, Reply]),
        Client ! {reply, Ticket, Reply},
        engine()
    end.

held(T) -> receive {held, T} -> nil after 10000 -> error(no_barrier) end.
release({Pid, _} = T) -> io:format("release ~p~n", [Pid]), Pid ! {release, T}, nil.
await(T) -> receive {reply, T, Reply} -> Reply after 10000 -> error(no_reply) end.
pending(T) -> receive {reply, T, _} -> false after 0 -> true end.

kill(Hub) ->
    Pids = [Hub | gen_server:call(Hub, engines)],
    Refs = [monitor(process, P) || P <- Pids],
    exit(Hub, kill),
    [receive {'DOWN', R, process, P, killed} -> io:format("DOWN ~p~n", [P])
     after 5000 -> error(not_killed) end || R <- Refs], nil.

% One interactive psql per transaction; only hex digits cross into SQL literals.
lit(B) -> ["convert_from(decode('", binary:encode_hex(B), "','hex'),'UTF8')"].
hex(Expr) -> ["encode(convert_to(", Expr, ",'UTF8'),'hex')"].

transact({request, User, Agent, Key, Payload} = Req, Mode, Barrier) ->
    P = connect(),
    Scope = ["owner=",lit(User)," AND agent=",lit(Agent)],
    Id = [Scope," AND id=",lit(Key)],
    <<"locked">> = ask(P, ["BEGIN; SELECT 'locked' FROM agents WHERE ", Scope, " FOR UPDATE;"]),
    Lookup = ["SELECT coalesce((SELECT 'hit:' || ",hex("payload")," || ':' || ",hex("answer"),
              " FROM turns WHERE ",Id,"), 'new:' || coalesce((SELECT ",hex("answer"),
              " FROM turns WHERE ",Scope," ORDER BY seq DESC LIMIT 1),''));"],
    case ask(P, Lookup) of
        <<"hit:", Pair/binary>> ->
            [Saved, Result] = binary:split(Pair, <<":">>),
            commit(P),
            durable_turns:decide(binary:decode_hex(Saved), Req, binary:decode_hex(Result));
        <<"new:", Context/binary>> ->
            case Mode of hold -> Barrier(); _ -> ok end,
            Answer = durable_turns:model(binary:decode_hex(Context), Req),
            Keys = [lit(User),",",lit(Agent),",",lit(Key),","],
            <<"written">> = ask(P, ["INSERT INTO turns(owner,agent,id,payload,answer) VALUES (",
                Keys,lit(Payload),",",lit(Answer),"); INSERT INTO effects VALUES (",Keys,lit(Answer),
                "); SELECT 'written';"]),
            case Mode of
                rollback ->
                    port_command(P, "SELECT 1/0;\n"),
                    receive {P, {exit_status, 3}} -> rolled_back after 5000 -> error(no_abort) end;
                _ -> commit(P), {fresh, Answer}
            end
    end.

connect() ->
    "/sandbox" = os:getenv("PGHOST"),
    open_port({spawn_executable, os:find_executable("psql")},
        [binary, {line, 8192}, exit_status, {args,["-XqAt", "-v", "ON_ERROR_STOP=1", "-f", "-"]}]).

ask(P, Sql) ->
    port_command(P, [Sql,"\n"]),
    receive
        {P, {data, {eol, Line}}} -> Line;
        {P, {exit_status, Code}} -> error({psql, Code})
    after 5000 -> error(sql_timeout) end.

commit(P) -> <<"ok">> = ask(P, "COMMIT; SELECT 'ok';"), close(P).
close(P) ->
    port_command(P, "\\q\n"),
    receive {P, {exit_status, 0}} -> ok after 5000 -> error(psql_exit) end.
query(Sql) -> P = connect(), Row = ask(P, Sql), close(P), Row.
