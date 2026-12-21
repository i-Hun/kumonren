-module(guard_ffi).
-export([find/3]).

find(Text, Names, Values) when is_binary(Text) ->
    case any_match(Text, Names) of
        true -> {error, forbidden_material};
        false ->
            case any_match(Text, Values) of
                true -> {error, forbidden_material};
                false -> {ok, nil}
            end
    end;
find(_, _, _) -> {error, forbidden_material}.

any_match(_Text, []) -> false;
any_match(Text, [Token | Rest]) when is_binary(Token) ->
    case binary:match(Text, Token) of
        nomatch -> any_match(Text, Rest);
        _ -> true
    end;
any_match(Text, [_ | Rest]) -> any_match(Text, Rest).
