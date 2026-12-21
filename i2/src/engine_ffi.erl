-module(engine_ffi).
-behaviour(gen_server).
-export([start/0, begin_trial/1, remember/1, finish/0, history_len/0,
         history/0, stop/0, owner_alive/1, owner_registered/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

-define(NAME, i2_engine).

start() ->
    case whereis(?NAME) of
        undefined ->
            case gen_server:start_link({local, ?NAME}, ?MODULE, [], []) of
                {ok, _Pid} -> nil;
                _ -> nil
            end;
        _ -> nil
    end.

begin_trial(TrialId) when is_binary(TrialId) ->
    persistent_term:put({i2_engine_owner, TrialId}, self()),
    gen_server:call(?NAME, {begin_trial, TrialId}).

owner_alive(TrialId) when is_binary(TrialId) ->
    case persistent_term:get({i2_engine_owner, TrialId}, undefined) of
        undefined -> false;
        Pid -> erlang:is_process_alive(Pid)
    end.

owner_registered(TrialId) when is_binary(TrialId) ->
    persistent_term:get({i2_engine_owner, TrialId}, undefined) =/= undefined.

remember(Tag) when is_binary(Tag) ->
    gen_server:call(?NAME, {remember, Tag}).

finish() ->
    case gen_server:call(?NAME, finish) of
        _ -> nil
    end.

history_len() ->
    gen_server:call(?NAME, history_len).

history() ->
    gen_server:call(?NAME, history).

stop() ->
    case whereis(?NAME) of
        undefined -> nil;
        Pid -> catch gen_server:stop(Pid), nil
    end.

init([]) ->
    {ok, #{trial_id => undefined, state => idle, history => []}};
init(_) ->
    {ok, #{trial_id => undefined, state => idle, history => []}}.

handle_call({begin_trial, TrialId}, _From, State) ->
    case maps:get(state, State) of
        running -> {reply, {error, conflict}, State};
        _ ->
            Next = State#{trial_id := TrialId, state := running, history := []},
            {reply, {ok, nil}, Next}
    end;
handle_call({remember, Tag}, _From, State) ->
    History = maps:get(history, State) ++ [Tag],
    {reply, nil, State#{history := History}};
handle_call(finish, _From, State) ->
    {reply, nil, State#{state := idle}};
handle_call(history_len, _From, State) ->
    {reply, length(maps:get(history, State)), State};
handle_call(history, _From, State) ->
    {reply, maps:get(history, State), State};
handle_call(_, _From, State) ->
    {reply, {error, denied}, State}.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.
