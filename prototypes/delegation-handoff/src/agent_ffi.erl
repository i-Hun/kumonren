-module(agent_ffi).
-behaviour(gen_server).
-export([start/6, execute/2, info/1, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start(Principal, Id, Kind, Team, Callable, Exchange) ->
    State = #{principal => Principal, id => Id, kind => Kind, team => Team,
              callable => Callable, exchange => Exchange},
    {ok, Agent} = gen_server:start(?MODULE, State, []),
    {Agent, State}.

execute({Agent, _}, Call) ->
    gen_server:call(Agent, {execute, Call}, infinity).

info({Agent, State}) -> true = erlang:is_process_alive(Agent), State.

stop({Agent, _}) -> gen_server:stop(Agent), nil.

init(State) -> {ok, State}.

handle_call({execute, Call}, _From, State) ->
    Owner = maps:get(principal, State),
    CallId = maps:get(call_id, Call),
    CardId = maps:get(card_id, Call),
    Question = maps:get(question, Call),
    Sessions = maps:get(sessions, Call, []),
    Reply = case db_ffi:existing_answer(CallId) of
        {ok, Answer} -> {ok, Answer};
        none ->
            case db_ffi:prepare_steps(CardId, CallId, Question, Owner) of
                {ok, _} ->
                    case db_ffi:execute_steps(CardId, CallId, Question, Owner) of
                        {ok, Answer, Digest} ->
                            process_ffi:point(<<"after_run">>),
                            case db_ffi:commit_call(CallId, Answer, Digest, 1, Sessions) of
                                {ok, _} ->
                                    case os:getenv("HANDOFF_CRASH_AFTER_COMMIT") of
                                        "1" -> erlang:halt(70);
                                        _ -> ok
                                    end,
                                    process_ffi:point(<<"after_commit">>),
                                    {ok, Answer};
                                {error, cancelled} ->
                                    db_ffi:stop_call(CallId),
                                    {error, cancelled};
                                {error, E} -> {error, E}
                            end;
                        {error, E} -> {error, E}
                    end;
                {error, E} -> {error, E}
            end;
        {error, E} -> {error, E}
    end,
    {reply, Reply, State};
handle_call(_, _, State) ->
    {reply, {error, denied}, State}.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.
