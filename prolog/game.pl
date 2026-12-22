:- module(game, [initial/1, apply/4, view/2, decode_state/2, encode_state/2,
                 encode_action/2, decode_action/2, best_action/2, best_action/3,
                 quick_action/3, route_action/2, distance/4]).
:- use_module(library(lists)).
:- use_module(library(apply)).
:- use_module(library(pairs)).

% state(Turn, NorthPawn, SouthPawn, NorthWalls, SouthWalls, Walls, Winner).
% North starts at the top and heads down. Coordinates are zero-based.
initial(state(1, p(4,0), p(4,8), 8, 8, [], 0)).

opponent(1, 2).
opponent(2, 1).
pawn(1, state(_,P,_,_,_,_,_), P).
pawn(2, state(_,_,P,_,_,_,_), P).
stock(1, state(_,_,_,N,_,_,_), N).
stock(2, state(_,_,_,_,N,_,_), N).

goal(1, p(X,8)) :- between(3,5,X).
goal(2, p(X,0)) :- between(3,5,X).

cell(p(X,Y)) :- integer(X), integer(Y), between(0,8,X), between(0,8,Y).
anchor(X,Y) :- integer(X), integer(Y), between(0,7,X), between(0,7,Y).

step(0,-1). step(0,1). step(-1,0). step(1,0).

offset(p(X,Y), DX,DY, p(NX,NY)) :- NX is X+DX, NY is Y+DY.

blocked(p(X,Y), p(X,NY), Walls) :-
    Row is min(Y,NY), Left is X-1,
    (memberchk(w(h,X,Row),Walls) ; memberchk(w(h,Left,Row),Walls)).
blocked(p(X,Y), p(NX,Y), Walls) :-
    Col is min(X,NX), Above is Y-1,
    (memberchk(w(v,Col,Y),Walls) ; memberchk(w(v,Col,Above),Walls)).

open_step(P, DX,DY, Walls, Q) :-
    offset(P,DX,DY,Q), cell(Q), \+ blocked(P,Q,Walls).

destination(P, Opp, Walls, Q) :-
    step(DX,DY),
    open_step(P,DX,DY,Walls,Next),
    ( Next \== Opp -> Q=Next
    ; open_step(Opp,DX,DY,Walls,Jump) -> Q=Jump
    ; SX is abs(DY), SY is abs(DX),
      (open_step(Opp,SX,SY,Walls,Q)
      ; RX is -SX, RY is -SY, open_step(Opp,RX,RY,Walls,Q))
    ).

pawn_actions(S, Actions) :-
    S=state(T,_,_,_,_,Walls,0),
    opponent(T, Other), pawn(T,S,P), pawn(Other,S,Opp),
    findall(move(Q), destination(P,Opp,Walls,Q), Moves),
    sort(Moves,Actions).

conflict(w(D,X,Y), w(E,A,B)) :-
    ( D \== E -> X=:=A, Y=:=B
    ; D=h -> Y=:=B, abs(X-A)=<1
    ; X=:=A, abs(Y-B)=<1
    ).

% A breadth-first search considers walls and ignores pawn occupancy.
% Mark cells on enqueue so each layer visits each square at most once.
distance(Player, Start, Walls, D) :-
    path_distance(Player,Start,walk_neighbor(Walls),D).

path_distance(Player, Start, Neighbor, D) :-
    cell_bit(Start,Bit),
    layer([Start],Bit,0,Player,Neighbor,D).

walk_neighbor(Walls,P,Q) :- step(DX,DY), open_step(P,DX,DY,Walls,Q).

pawn_neighbor(Opp,Walls,P,Q) :- destination(P,Opp,Walls,Q).

cell_bit(p(X,Y), Bit) :- Bit is 1 << (9*Y+X).

layer(Cells, Seen, Depth, Player, Neighbor, D) :-
    Cells=[_|_],
    ( member(P,Cells), goal(Player,P) -> D=Depth
    ; expand_layer(Cells,Neighbor,Seen,NextSeen,[],Next),
      Depth1 is Depth+1,
      layer(Next,NextSeen,Depth1,Player,Neighbor,D)
    ).

expand_layer([],_,Seen,Seen,Acc,Acc).
expand_layer([P|Ps],Neighbor,Seen,Final,Acc,Next) :-
    findall(Q,call(Neighbor,P,Q),Neighbors),
    add_unseen(Neighbors,Seen,Seen1,Acc,Acc1),
    expand_layer(Ps,Neighbor,Seen1,Final,Acc1,Next).

add_unseen([],Seen,Seen,Acc,Acc).
add_unseen([P|Ps],Seen,Final,Acc,Next) :-
    cell_bit(P,Bit),
    ( Seen /\ Bit =:= 0 -> Seen1 is Seen \/ Bit, Acc1=[P|Acc]
    ; Seen1=Seen, Acc1=Acc
    ),
    add_unseen(Ps,Seen1,Final,Acc1,Next).

apply(state(T,A,B,NA,NB,W,Winner), Action, Result, Code) :-
    S=state(T,A,B,NA,NB,W,Winner),
    ( Winner \= 0 -> Result=S, Code=finished
    ; Action=move(Q) ->
        pawn_actions(S, Moves),
        ( memberchk(Action,Moves) ->
          opponent(T,Next), (goal(T,Q) -> Won=T ; Won=0),
          (T=1 -> Result=state(Next,Q,B,NA,NB,W,Won)
          ; Result=state(Next,A,Q,NA,NB,W,Won)),
          Code=ok
        ; Result=S, Code=illegal_move
        )
    ; Action=wall(G), G=w(Dir,X,Y), memberchk(Dir,[h,v]), anchor(X,Y) ->
        ( stock(T,S,0) -> Result=S, Code=no_walls
        ; member(Existing,W), conflict(G,Existing) -> Result=S, Code=wall_conflict
        ; Walls=[G|W], distance(1,A,Walls,_), distance(2,B,Walls,_) ->
          opponent(T,Next),
          (T=1 -> N1 is NA-1, Result=state(Next,A,B,N1,NB,Walls,0)
          ; N2 is NB-1, Result=state(Next,A,B,NA,N2,Walls,0)),
          Code=ok
        ; Result=S, Code=path_blocked
        )
    ; Result=S, Code=invalid_action
    ).

coord(p(X,Y), _{x:X,y:Y}).
wall_dict(w(D,X,Y), _{dir:D,x:X,y:Y}).

encode_action(move(P), Dict) :- coord(P,C), Dict=C.put(type,move).
encode_action(wall(W), Dict) :- wall_dict(W,C), Dict=C.put(type,wall).

decode_action(D, Action) :-
    is_dict(D), integer(D.x), integer(D.y),
    ( D.type == move -> Action=move(p(D.x,D.y))
    ; D.type == wall, memberchk(D.dir,[h,v]) -> Action=wall(w(D.dir,D.x,D.y))
    ).

encode_state(state(T,A,B,NA,NB,W,Won), Dict) :-
    coord(A,A1), coord(B,B1), maplist(wall_dict,W,W1),
    Dict=_{turn:T,north:A1,south:B1,northWalls:NA,southWalls:NB,walls:W1,winner:Won}.

dict_coord(D,p(D.x,D.y)).
dict_wall(D,w(D.dir,D.x,D.y)).
decode_state(D,state(D.turn,A,B,D.northWalls,D.southWalls,W,D.winner)) :-
    dict_coord(D.north,A), dict_coord(D.south,B), maplist(dict_wall,D.walls,W).

view(S, View) :-
    encode_state(S,State),
    ( S=state(_,_,_,_,_,_,0) -> pawn_actions(S,Actions) ; Actions=[] ),
    maplist(encode_action,Actions,Moves),
    View=State.put(moves,Moves).

% Search both sides for three plies. Rank using BFS distance, then keep
% every pawn move and up to four promising legal wall moves at each ply.
best_action(State, Best) :- best_action(State, [], Best).

best_action(State, Recent, Best) :-
    State=state(Player,_,_,_,_,_,0),
    candidates(State, Ranked),
    pawn(Player,State,Here),
    ( pawn_visits(State,Recent,Here,Visits), Visits>0,
      escape_route(State,Recent,Ranked,Best) -> true
    ; select_best(Ranked,Player,Recent,2,-10000,none,Choice),
      ( Choice=move(Cell), pawn_visits(State,Recent,Cell,Previous), Previous>0,
        escape_route(State,Recent,Ranked,Best) -> true
      ; Best=Choice
      )
    ).

% Compare positions at the start of this player's turns. The other pawn can
% move during an oscillation, but adding a wall changes the routes.
pawn_visits(state(T,_,_,_,_,Walls,0), Recent, Cell, Count) :-
    findall(1,(member(S,Recent), S=state(T,_,_,_,_,Walls,0), pawn(T,S,Cell)),Visits),
    length(Visits,Count).

% Follow a real pawn route, including jumps around a stationary opponent.
% Prefer less visited squares when the remaining routes have similar lengths.
route_moves(State, Recent, Ranked, Ordered) :-
    State=state(T,_,_,_,_,Walls,0),
    opponent(T,Other), pawn(Other,State,Opp),
    findall(key(Obstructed,Cost,Visits)-(move(Cell)-Next),
        (member(move(Cell)-Next,Ranked),
         ( path_distance(T,Cell,pawn_neighbor(Opp,Walls),D) -> Obstructed=0
         ; distance(T,Cell,Walls,D), Obstructed=1 ),
         pawn_visits(State,Recent,Cell,Visits),
         Cost is D+2*Visits), Pairs),
    keysort(Pairs,Sorted), pairs_values(Sorted,Ordered).

next_player_can_win(State) :-
    State=state(T,_,_,_,_,_,0),
    pawn_actions(State,Moves),
    member(move(Cell),Moves), goal(T,Cell).

safe_route(Ordered, Best) :-
    member(Best-Next,Ordered),
    \+ next_player_can_win(Next), !.

% When every route move allows an immediate win, keep the tactical search
% if it has a defensive wall to consider.
escape_route(State, Recent, Ranked, Best) :-
    route_moves(State,Recent,Ranked,Ordered),
    ( safe_route(Ordered,Best) -> true
    ; \+ (member(wall(_)-Next,Ranked), \+ next_player_can_win(Next)),
      Ordered=[Best-_|_]
    ).

% Used as the emergency reply if the bot worker is unavailable.
route_action(State, Best) :-
    pawn_actions(State,Moves),
    findall(A-Next,(member(A,Moves),apply(State,A,Next,ok)),Ranked),
    escape_route(State,[],Ranked,Best).

% The successor is compared to actual game history, not speculative branches.
% Wall order stays stable between pawn moves. Repeating more often costs more.
repetition_penalty(State, Recent, Penalty) :-
    include(==(State),Recent,Visits),
    length(Visits,Count),
    Penalty is min(2000,28*Count*Count).

% If the deeper search runs out of time, score the legal successors directly.
quick_action(State, Recent, Best) :-
    State=state(Player,_,_,_,_,_,0),
    candidates(State, Ranked),
    ( escape_route(State,Recent,Ranked,Best) -> true
    ; findall(Key-Action,
          (member(Action-Next,Ranked), repetition_penalty(Next,Recent,Penalty),
           minimax(Next,search(Player,Penalty),0,-10000,10000,Score),
           Key is -Score), Scored),
      keysort(Scored,[_-Best|_])
    ).

select_best([],_,_,_,_,Best,Best).
select_best([Action-Next|More], Player, Recent, Depth, Alpha, Previous, Best) :-
    repetition_penalty(Next,Recent,Penalty),
    minimax(Next,search(Player,Penalty),Depth,Alpha,10000,Score),
    ( Score>Alpha -> A=Score, Choice=Action ; A=Alpha, Choice=Previous ),
    select_best(More,Player,Recent,Depth,A,Choice,Best).

minimax(S, Search, Depth, Alpha, Beta, Score) :-
    Search=search(Player,Penalty),
    S=state(Turn,_,_,_,_,_,Winner),
    ( Winner=\=0 -> (Winner=Player -> Score is 9000+Depth ; Score is -9000-Depth)
    ; Depth=0 -> evaluate(S,Player,Value), Score is Value-Penalty
    ; candidates(S, Ranked), D is Depth-1,
      ( Turn=Player -> maximize(Ranked,Search,D,Alpha,Beta,-10000,Score)
      ; minimize(Ranked,Search,D,Alpha,Beta,10000,Score)
      )
    ).

maximize([],_,_,_,_,Best,Best).
maximize([_-S|More],Search,D,Alpha,Beta,Best,Score) :-
    minimax(S,Search,D,Alpha,Beta,Value),
    B is max(Best,Value),
    ( B>=Beta -> Score=B
    ; A is max(Alpha,B), maximize(More,Search,D,A,Beta,B,Score)
    ).

minimize([],_,_,_,_,Best,Best).
minimize([_-S|More],Search,D,Alpha,Beta,Best,Score) :-
    minimax(S,Search,D,Alpha,Beta,Value),
    B is min(Best,Value),
    ( B=<Alpha -> Score=B
    ; Bound is min(Beta,B), minimize(More,Search,D,Alpha,Bound,B,Score)
    ).

evaluate(S,Player,Score) :-
    S=state(_,A,B,NA,NB,W,Winner),
    ( Winner=\=0 -> NorthScore is (3-2*Winner)*9000
    ; distance(1,A,W,DA), distance(2,B,W,DB),
      A=p(AX,_), B=p(BX,_),
      NorthScore is 18*(DB-DA)+4*(NA-NB)+abs(BX-4)-abs(AX-4)
    ),
    Score is (3-2*Player)*NorthScore.

candidates(S, Ranked) :-
    S=state(T,_,_,_,_,_,0),
    pawn_actions(S,Moves),
    findall(Key-(A-Next), (member(A,Moves), ranked_action(S,T,A,Key,Next)), MovePairs),
    wall_candidates(S,T,WallPairs),
    append(MovePairs,WallPairs,Pairs), keysort(Pairs,Ordered), pairs_values(Ordered,Ranked).

ranked_action(S,T,A,Key,Next) :-
    apply(S,A,Next,ok), evaluate(Next,T,Score),
    Key is -Score.

wall_candidates(S,T,Best) :-
    ( stock(T,S,0) -> Best=[]
    ; opponent(T,Other), pawn(Other,S,p(OX,OY)),
      S=state(_,_,_,_,_,Walls,0),
      findall(Dist-wall(w(D,X,Y)),
          (between(0,7,X),between(0,7,Y),member(D,[h,v]),
           \+ (member(W,Walls), conflict(w(D,X,Y),W)),
           Dist is abs(2*X+1-2*OX)+abs(2*Y+1-2*OY)), Nearby),
      keysort(Nearby,Sorted), prefix(16,Sorted,Shortlist),
      findall(Key-(A-Next),
          (member(_-A,Shortlist),ranked_action(S,T,A,Key,Next)), Scored),
      keysort(Scored,Ordered), prefix(4,Ordered,Best)
    ).

prefix(0,_,[]) :- !.
prefix(_,[],[]) :- !.
prefix(N,[H|Tail],[H|Rest]) :- M is N-1, prefix(M,Tail,Rest).
