:- encoding(utf8).
:- use_module(library(http/json)).
:- use_module(game).
:- initialization(main, main).

main :-
    set_stream(user_input,encoding(utf8)), set_stream(user_output,encoding(utf8)),
    catch((json_read_dict(user_input, Request, [value_string_as(atom)]),
           (once(handle(Request,Reply)) -> true ; Reply=_{ok:false,code:invalid_action})),
          _, Reply=_{ok:false,code:invalid_action}),
    json_write_dict(user_output,Reply,[width(0)]), nl, flush_output.

handle(D, _{ok:true,state:View}) :- D.op==init, initial(S), view(S,View).
handle(D, Reply) :-
    D.op==apply, decode_state(D.state,S), decode_action(D.action,A),
    apply(S,A,Next,Code),
    ( Code==ok ->
      view(Next,View), Response=_{ok:true,state:View},
      ( get_dict(solo,D,true), Next=state(2,_,_,_,_,_,0),
        route_action(Next,Move), encode_action(Move,Fallback) ->
        Reply=Response.put(fallback,Fallback)
      ; Reply=Response
      )
    ; Reply=_{ok:false,code:Code}
    ).
