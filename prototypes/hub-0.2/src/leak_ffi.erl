-module(leak_ffi).
-export([tokens_found/2]).

tokens_found(Text, Tokens) ->
    case mutation_ffi:active(<<"leak_blind">>) of
        true -> [];
        false -> found(Text, Tokens, [])
    end.

found(_Text, [], Acc) -> lists:reverse(Acc);
found(Text, [Token | Rest], Acc) when is_binary(Token) ->
    case binary:match(Text, Token) of
        nomatch -> found(Text, Rest, Acc);
        _ -> found(Text, Rest, [Token | Acc])
    end;
found(Text, [_ | Rest], Acc) -> found(Text, Rest, Acc).
