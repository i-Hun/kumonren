-module(runtime_ffi).
-behaviour(gen_server).
-export([start/0, bind/2, principal/1, start_agent/6, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start() ->
    {ok, Exchange} = exchange_ffi:start(),
    {ok, Runtime} = gen_server:start(?MODULE, Exchange, []),
    Runtime.

bind(Runtime, Principal) ->
    gen_server:call(Runtime, {bind, Principal}).

principal({session, Runtime, Ref}) ->
    gen_server:call(Runtime, {principal, Ref}).

start_agent(Runtime, {session, _, Ref}, Id, Kind, Team, Callable) ->
    gen_server:call(Runtime, {agent, Ref, Id, Kind, Team, Callable}).

stop(Runtime) ->
    Agents = gen_server:call(Runtime, agents),
    lists:foreach(fun(Agent) -> catch agent_ffi:stop(Agent) end,
                  maps:values(Agents)),
    Exchange = gen_server:call(Runtime, exchange),
    gen_server:stop(Runtime),
    catch gen_server:stop(Exchange),
    nil.

init(Exchange) ->
    {ok, #{exchange => Exchange, sessions => #{}, agents => #{}}}.

handle_call(exchange, _From, State) ->
    {reply, maps:get(exchange, State), State};
handle_call(agents, _From, State) ->
    {reply, maps:get(agents, State), State};
handle_call({bind, Principal}, _From, State) ->
    Ref = make_ref(),
    Sessions = maps:put(Ref, Principal, maps:get(sessions, State)),
    {reply, {session, self(), Ref}, State#{sessions := Sessions}};
handle_call({principal, Ref}, _From, State) ->
    case maps:find(Ref, maps:get(sessions, State)) of
        {ok, Principal} -> {reply, Principal, State};
        error -> {reply, {error, denied}, State}
    end;
handle_call({agent, Ref, Id, Kind, Team, Callable}, _From, State) ->
    case maps:find(Ref, maps:get(sessions, State)) of
        error -> {reply, {error, denied}, State};
        {ok, Principal} ->
            Agent = agent_ffi:start(Principal, Id, Kind, Team, Callable,
                                    maps:get(exchange, State)),
            Agents = maps:put(Id, Agent, maps:get(agents, State)),
            {reply, Agent, State#{agents := Agents}}
    end;
handle_call(_, _, State) ->
    {reply, {error, denied}, State}.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.
