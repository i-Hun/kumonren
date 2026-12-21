-module(auth_ffi).
-export([secret/0, new_id/1, sha256_hex/1, session_mint/3, session_verify/1,
         session_revoke/1, token_mint/3, token_verify/1]).

-define(TOKEN_TTL, 900).

%% ------------------------------------------------------------------ helpers

secret() ->
    case persistent_term:get({i1, secret}, undefined) of
        undefined ->
            _ = application:ensure_all_started(crypto),
            New = binary:encode_hex(crypto:strong_rand_bytes(32), lowercase),
            persistent_term:put({i1, secret}, New),
            New;
        Secret -> Secret
    end.

new_id(Prefix) ->
    Hex = binary:encode_hex(crypto:strong_rand_bytes(8), lowercase),
    <<Prefix/binary, "_", Hex/binary>>.

sha256_hex(Bin) ->
    binary:encode_hex(crypto:hash(sha256, Bin), lowercase).

hmac_hex(Key, Data) ->
    binary:encode_hex(crypto:mac(hmac, sha256, Key, Data), lowercase).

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

same_mac(Expected, Given) ->
    secure_eq(crypto:hash(sha256, Expected), crypto:hash(sha256, Given)).

b64url(Bin) ->
    B64 = base64:encode(Bin),
    B1 = binary:replace(B64, <<"+">>, <<"-">>, [global]),
    B2 = binary:replace(B1, <<"/">>, <<"_">>, [global]),
    binary:replace(B2, <<"=">>, <<>>, [global]).

b64url_decode(Bin) ->
    B1 = binary:replace(Bin, <<"-">>, <<"+">>, [global]),
    B2 = binary:replace(B1, <<"_">>, <<"/">>, [global]),
    Pad = case byte_size(B2) rem 4 of
        2 -> <<"==">>;
        3 -> <<"=">>;
        _ -> <<>>
    end,
    base64:decode(<<B2/binary, Pad/binary>>).

json_bin(Term) -> iolist_to_binary(json:encode(Term)).

%% ---------------------------------------------------------------- sessions

session_mint(Principal, Agent, TtlSec) ->
    SessionId = new_id(<<"sess">>),
    Signature = hmac_hex(secret(), SessionId),
    Expires = erlang:system_time(second) + TtlSec,
    case db_ffi:session_insert(SessionId, Principal, Agent, Signature, Expires) of
        {ok, nil} ->
            {ok, <<SessionId/binary, ".", Signature/binary>>};
        _ -> {error, denied}
    end.

session_verify(Token) when is_binary(Token) ->
    case binary:split(Token, <<".">>, [global]) of
        [SessionId, Signature] when SessionId =/= <<>>, Signature =/= <<>> ->
            Expected = hmac_hex(secret(), SessionId),
            case same_mac(Expected, Signature) of
                false -> {error, denied};
                true ->
                    case db_ffi:session_get(SessionId) of
                        {ok, {session, Principal, Agent, Stored, Expires, Revoked}} ->
                            Checks = not Revoked
                                     andalso same_mac(Stored, Signature),
                            case Checks of
                                false -> {error, denied};
                                true ->
                                    case Expires =< erlang:system_time(second) of
                                        true -> {error, expired};
                                        false ->
                                            {ok, {session, SessionId, Principal,
                                                  Agent}}
                                    end
                            end;
                        _ -> {error, denied}
                    end
            end;
        _ -> {error, denied}
    end;
session_verify(_) ->
    {error, denied}.

session_revoke(Token) when is_binary(Token) ->
    case binary:split(Token, <<".">>, [global]) of
        [SessionId, Signature] when SessionId =/= <<>>, Signature =/= <<>> ->
            Expected = hmac_hex(secret(), SessionId),
            case same_mac(Expected, Signature) of
                true ->
                    case db_ffi:session_revoke(SessionId) of
                        ok -> {ok, nil};
                        _ -> {error, denied}
                    end;
                false -> {error, denied}
            end;
        _ -> {error, denied}
    end;
session_revoke(_) ->
    {error, denied}.

%% ------------------------------------------------------------- turn tokens

token_mint(TrialId, Jti, Model) ->
    Now = erlang:system_time(second),
    Claims = #{<<"sub">> => <<"atlas-comparer">>,
               <<"act">> => <<"human:owner">>,
               <<"scp">> => [<<"atlas.read">>],
               <<"mdl">> => [Model],
               <<"tid">> => TrialId,
               <<"jti">> => Jti,
               <<"iat">> => Now,
               <<"exp">> => Now + ?TOKEN_TTL,
               <<"hep">> => 1,
               <<"sep">> => 1,
               <<"pv">> => 1},
    ClaimsJson = json_bin(Claims),
    Payload = b64url(ClaimsJson),
    Mac = hmac_hex(secret(), Payload),
    {<<"tk.", Payload/binary, ".", Mac/binary>>, ClaimsJson}.

token_verify(Token) when is_binary(Token) ->
    case binary:split(Token, <<".">>, [global]) of
        [<<"tk">>, Payload, Mac] when Payload =/= <<>>, Mac =/= <<>> ->
            Expected = hmac_hex(secret(), Payload),
            case same_mac(Expected, Mac) of
                false -> {error, denied};
                true -> decode_claims(Payload)
            end;
        _ -> {error, denied}
    end;
token_verify(_) ->
    {error, denied}.

decode_claims(Payload) ->
    try json:decode(b64url_decode(Payload)) of
        Claims when is_map(Claims) -> claims_fields(Claims);
        _ -> {error, denied}
    catch _:_ -> {error, denied}
    end.

claims_fields(Claims) ->
    case {binary_field(Claims, <<"sub">>), binary_field(Claims, <<"act">>),
          binary_list_field(Claims, <<"scp">>), binary_list_field(Claims, <<"mdl">>),
          binary_field(Claims, <<"tid">>), binary_field(Claims, <<"jti">>),
          int_field(Claims, <<"iat">>), int_field(Claims, <<"exp">>),
          int_field(Claims, <<"hep">>), int_field(Claims, <<"sep">>),
          int_field(Claims, <<"pv">>)} of
        {{ok, Sub}, {ok, Act}, {ok, Scp}, {ok, Mdl}, {ok, Tid}, {ok, Jti},
         {ok, Iat}, {ok, Exp}, {ok, Hep}, {ok, Sep}, {ok, Pv}} ->
            case Exp =< erlang:system_time(second) of
                true -> {error, expired};
                false ->
                    {ok, {claims, Sub, Act, Scp, Mdl, Tid, Jti, Iat, Exp, Hep,
                          Sep, Pv}}
            end;
        _ -> {error, denied}
    end.

binary_field(Map, Key) ->
    case maps:get(Key, Map, undefined) of
        Value when is_binary(Value), Value =/= <<>> -> {ok, Value};
        _ -> {error, bad}
    end.

binary_list_field(Map, Key) ->
    case maps:get(Key, Map, undefined) of
        Values when is_list(Values), Values =/= [] ->
            case lists:all(fun(V) -> is_binary(V) end, Values) of
                true -> {ok, Values};
                false -> {error, bad}
            end;
        _ -> {error, bad}
    end.

int_field(Map, Key) ->
    case maps:get(Key, Map, undefined) of
        Value when is_integer(Value) -> {ok, Value};
        _ -> {error, bad}
    end.
