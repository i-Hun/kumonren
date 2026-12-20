-module(exchange_ffi).
-behaviour(gen_server).
-export([start/0, delegate/5, private_steps/3, receive_delivery/3,
         review_read/2, change_reviewer/4, resubmit/4, accept_review/3, stop/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2]).

start() -> gen_server:start(?MODULE, [], []).

delegate(Exchange, Caller, Target, Question, Key) ->
    gen_server:call(Exchange, {delegate, Caller, Target, Question, Key}, infinity).

private_steps(Agent, Session, CallId) ->
    try
        Principal = runtime_ffi:principal(Session),
        Info = agent_ffi:info(Agent),
        AgentId = maps:get(id, Info),
        case db_ffi:private_steps(CallId, AgentId, Principal) of
            {ok, Steps} -> {ok, Steps};
            {error, _} = Error -> normalize_error(Error);
            _ -> {error, unavailable}
        end
    catch _:_ -> {error, unavailable}
    end.

receive_delivery(Agent, Session, CallId) ->
    try
        Principal = runtime_ffi:principal(Session),
        AgentId = maps:get(id, agent_ffi:info(Agent)),
        case db_ffi:receive_delivery(CallId, Principal, AgentId) of
            {ok, Answer} -> {ok, {answer, Answer}};
            {error, _} = Error -> normalize_error(Error);
            _ -> {error, unavailable}
        end
    catch _:_ -> {error, unavailable}
    end.

stop(Exchange) -> gen_server:stop(Exchange), nil.

init([]) -> {ok, #{}}.

handle_call({delegate, Caller, Target, Question, Key}, From, State) ->
    spawn(fun() ->
        Reply = try do_delegate(Caller, Target, Question, Key)
               catch _:_ -> {error, unavailable}
               end,
        gen_server:reply(From, Reply)
    end),
    {noreply, State};
handle_call(_, _, State) ->
    {reply, {error, denied}, State}.

do_delegate(Caller, Target, Question, Key) ->
    TargetInfo = agent_ffi:info(Target),
    CallerId = maps:get(id, Caller),
    Principal = maps:get(principal, Caller),
    TargetId = maps:get(id, TargetInfo),
    TargetKind = maps:get(kind, TargetInfo),
    TargetPrincipal = maps:get(principal, TargetInfo),
    Callable = maps:get(callable, TargetInfo),
    Self = CallerId =:= TargetId,
    ValidQuestion = db_ffi:valid_field(Key) andalso db_ffi:valid_field(Question)
                    andalso planner:valid_question(Question),
    Allowed = not Self
              andalso TargetKind =:= <<"team">>
              andalso lists:member(Principal, Callable)
              andalso Key =/= <<>>
              andalso ValidQuestion,
    case Allowed of
        false when not ValidQuestion -> {error, conflict};
        false -> {error, denied};
        true ->
            case db_ffi:admit_call(Key, CallerId, TargetId, Principal,
                                   TargetPrincipal, Question, Principal,
                                   <<"synthetic">>, 1) of
                {ok, RunId} ->
                    Call = #{call_id => Key, run_id => RunId,
                             card_id => <<"card-", Key/binary>>,
                             question => Question, principal => Principal},
                    case agent_ffi:execute(Target, Call) of
                        {ok, Answer} ->
                            case db_ffi:receive_delivery(Key, Principal, CallerId) of
                                {ok, _} -> {ok, {answer, Answer}};
                                %% Explicit idempotent replay reads the cached response.
                                {error, none} -> {ok, {answer, Answer}};
                                _ -> {error, unavailable}
                            end;
                        {error, Reason} -> normalize_error({error, Reason})
                    end;
                {error, Reason} -> normalize_error({error, Reason})
            end
    end.

handle_cast(_, State) -> {noreply, State}.
handle_info(_, State) -> {noreply, State}.

failure(denied) -> denied;
failure(busy) -> busy;
failure(blocked) -> blocked;
failure(stale) -> stale;
failure(conflict) -> conflict;
failure(_) -> unavailable.

normalize_error({error, Reason}) -> {error, failure(Reason)};
normalize_error(_) -> {error, unavailable}.

review_read(Session, ReviewId) ->
    try db_ffi:review_read(ReviewId, runtime_ffi:principal(Session)) of
        {error, _} = Error -> normalize_error(Error);
        {review, _, _, _, _, _, _} = Review -> {ok, Review};
        _ -> {error, unavailable}
    catch _:_ -> {error, unavailable}
    end.

change_reviewer(Session, CardId, NewSession, ExpectedVersion) ->
    try db_ffi:change_reviewer(CardId, runtime_ffi:principal(Session),
                               runtime_ffi:principal(NewSession),
                               ExpectedVersion) of
        {ok, _} = Ok -> Ok;
        {error, _} = Error -> normalize_error(Error);
        _ -> {error, unavailable}
    catch _:_ -> {error, unavailable}
    end.

resubmit(Session, CardId, Digest, ExpectedVersion) ->
    try db_ffi:resubmit(CardId, runtime_ffi:principal(Session), Digest,
                        ExpectedVersion) of
        {ok, Review} -> {ok, Review};
        {error, _} = Error -> normalize_error(Error);
        _ -> {error, unavailable}
    catch _:_ -> {error, unavailable}
    end.

accept_review(Session, ReviewId, ExpectedVersion) ->
    try db_ffi:accept_review(ReviewId, runtime_ffi:principal(Session),
                             ExpectedVersion) of
        nil -> {ok, nil};
        {error, _} = Error -> normalize_error(Error);
        _ -> {error, unavailable}
    catch _:_ -> {error, unavailable}
    end.
