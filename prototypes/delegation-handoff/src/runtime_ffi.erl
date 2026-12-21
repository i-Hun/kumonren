-module(runtime_ffi).
-behaviour(gen_server).
-export([start/0, bind/2, principal/1, start_agent/6, session_token/1,
         session_from_token/1, resolve/1, stop_session/1, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start() ->
    {ok, _Secret} = db_ffi:ensure_secret(),
    {ok, _} = db_ffi:recover_orphans(),
    {ok, Exchange} = exchange_ffi:start(),
    {ok, Runtime} = gen_server:start(?MODULE, Exchange, []),
    Runtime.

bind(_Runtime, {bind_request, User, Agent, Family, Ttl}) ->
    case is_integer(Ttl) andalso Ttl >= 0 andalso Ttl =< 3600 of
        false -> {error, denied};
        true ->
            case db_ffi:binding_allowed(User, Agent, Family) of
                true -> create_bound_session(User, Agent, Family, Ttl);
                _ -> {error, denied}
            end
    end;
bind(_Runtime, _Request) ->
    {error, denied}.

create_bound_session(User, Agent, Family, Ttl) ->
    Id = <<"ses-", (binary:encode_hex(crypto:strong_rand_bytes(16)))/binary>>,
    case db_ffi:create_session(Id, User, Agent, Family, Ttl) of
        {ok, Expires} ->
            Sig = sign(db_ffi:secret(), Id, User, Agent, Family, Expires),
            case db_ffi:set_session_signature(Id, Sig) of
                {ok, updated} ->
                    {ok, {session, <<Id/binary, ".", Sig/binary>>}};
                _ -> {error, denied}
            end;
        _ -> {error, denied}
    end.

sign(Secret, Id, User, Agent, Family, Expires) ->
    Canonical = iolist_to_binary([Id, <<"|">>, User, <<"|">>, Agent, <<"|">>,
                                  Family, <<"|">>, integer_to_binary(Expires)]),
    binary:encode_hex(crypto:mac(hmac, sha256, Secret, Canonical)).

principal(Session) ->
    case resolve(Session) of
        {ok, Info} -> {ok, maps:get(user, Info)};
        _ -> {error, denied}
    end.

start_agent(Runtime, Session, Id, Kind, Team, Callable) ->
    gen_server:call(Runtime, {agent, Session, Id, Kind, Team, Callable}).

session_token({session, Token}) -> Token.

session_from_token(Token) -> {session, Token}.

resolve({session, Token}) when is_binary(Token) ->
    case binary:split(Token, <<".">>, [global]) of
        [Id, Sig] when Id =/= <<>>, Sig =/= <<>> ->
            case db_ffi:session_lookup(Id) of
                {ok, Info} ->
                    Expected = sign(db_ffi:secret(), Id, maps:get(user, Info),
                                    maps:get(agent, Info), maps:get(family, Info),
                                    maps:get(expires, Info)),
                    Stored = maps:get(signature, Info),
                    Checks = maps:get(live, Info)
                             andalso maps:get(active, Info)
                             andalso secure_eq(Expected, Sig)
                             andalso secure_eq(Stored, Sig),
                    case Checks of
                        true ->
                            {ok, #{user => maps:get(user, Info),
                                   agent => maps:get(agent, Info),
                                   family => maps:get(family, Info),
                                   session_id => Id,
                                   expires => maps:get(expires, Info)}};
                        false -> {error, denied}
                    end;
                _ -> {error, denied}
            end;
        _ -> {error, denied}
    end;
resolve(_) ->
    {error, denied}.

secure_eq(A, B) when is_binary(A), is_binary(B),
                     byte_size(A) =:= byte_size(B) ->
    eq_bytes(A, B, 0, 0);
secure_eq(_, _) ->
    false.

eq_bytes(A, _B, Index, Acc) when Index =:= byte_size(A) ->
    Acc =:= 0;
eq_bytes(A, B, Index, Acc) ->
    eq_bytes(A, B, Index + 1,
             Acc bor (binary:at(A, Index) bxor binary:at(B, Index))).

stop_session({session, Token}) when is_binary(Token) ->
    case resolve({session, Token}) of
        {ok, Info} ->
            case db_ffi:revoke_session(maps:get(session_id, Info)) of
                {ok, revoked} -> {ok, nil};
                _ -> {error, denied}
            end;
        _ -> {error, denied}
    end;
stop_session(_) ->
    {error, denied}.

kind_matches(<<"personal">>, <<"personal">>) -> true;
kind_matches(<<"team">>, <<"team">>) -> true;
kind_matches(_, _) -> false.

stop(Runtime) ->
    Agents = gen_server:call(Runtime, agents),
    lists:foreach(fun(Agent) -> catch agent_ffi:stop(Agent) end,
                  maps:values(Agents)),
    Exchange = gen_server:call(Runtime, exchange),
    gen_server:stop(Runtime),
    catch gen_server:stop(Exchange),
    nil.

init(Exchange) ->
    {ok, #{exchange => Exchange, agents => #{}}}.

handle_call(exchange, _From, State) ->
    {reply, maps:get(exchange, State), State};
handle_call(agents, _From, State) ->
    {reply, maps:get(agents, State), State};
handle_call({agent, Session, Id, Kind, Team, Callable}, _From, State) ->
    case resolve(Session) of
        {ok, Info} ->
            case maps:get(agent, Info) =:= Id andalso
                 kind_matches(Kind, maps:get(family, Info)) of
                true ->
                    Agent = agent_ffi:start(maps:get(user, Info), Id, Kind,
                                            Team, Callable,
                                            maps:get(exchange, State)),
                    Agents = maps:put(Id, Agent, maps:get(agents, State)),
                    {reply, {ok, Agent}, State#{agents := Agents}};
                false ->
                    {reply, {error, denied}, State}
            end;
        _ ->
            {reply, {error, denied}, State}
    end;
handle_call(_, _, State) ->
    {reply, {error, denied}, State}.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.
