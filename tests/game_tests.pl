:- begin_tests(game).
:- use_module('../prolog/game').
:- use_module(library(lists)).
:- use_module(library(debug), [assertion/1]).

test(initial_route_and_round_trip) :-
    initial(S), encode_state(S,D), decode_state(D,S1), assertion(S == S1),
    distance(1,p(4,0),[],8), distance(2,p(4,8),[],8).

test(actions_round_trip) :-
    forall(member(A,[move(p(4,1)),wall(w(h,3,2)),wall(w(v,7,7))]),
           (encode_action(A,Encoded), decode_action(Encoded,A))).

test(step_consumes_turn) :-
    initial(S), apply(S,move(p(4,1)),state(2,p(4,1),p(4,8),8,8,[],0),ok).

test(same_cell_rejected) :-
    initial(S), apply(S,move(p(4,0)),S,illegal_move).

test(diagonal_without_pawn_rejected) :-
    initial(S), apply(S,move(p(3,1)),S,illegal_move).

test(jump) :-
    S=state(1,p(4,3),p(4,4),8,8,[],0),
    apply(S,move(p(4,5)),state(2,p(4,5),p(4,4),8,8,[],0),ok),
    apply(S,move(p(3,4)),S,illegal_move),
    apply(S,move(p(4,4)),S,illegal_move).

test(diagonal_when_wall_behind) :-
    S=state(1,p(4,3),p(4,4),8,8,[w(h,4,4)],0),
    apply(S,move(p(3,4)),_,ok), apply(S,move(p(5,4)),_,ok),
    apply(S,move(p(4,5)),S,illegal_move).

test(diagonal_only_on_open_side) :-
    S=state(1,p(4,3),p(4,4),8,8,[w(h,4,4),w(v,3,4)],0),
    apply(S,move(p(3,4)),S,illegal_move), apply(S,move(p(5,4)),_,ok).

test(diagonal_when_edge_behind) :-
    S=state(1,p(4,7),p(4,8),8,8,[],0),
    apply(S,move(p(3,8)),state(_,_,_,_,_,_,1),ok).

test(wall_blocks_jump_to_opponent) :-
    S=state(1,p(4,3),p(4,4),8,8,[w(h,4,3)],0),
    forall(member(P,[p(4,4),p(4,5),p(3,4)]), apply(S,move(P),S,illegal_move)).

test(wall_consumes_stock_and_blocks_both_edges) :-
    initial(S), apply(S,wall(w(h,4,0)),R,ok),
    R=state(2,_,_,7,8,[w(h,4,0)],0),
    forall(member(X,[4,5]),
           (T=state(1,p(X,0),p(4,8),7,8,[w(h,4,0)],0),
            apply(T,move(p(X,1)),T,illegal_move))).

test(wall_conflicts) :-
    S=state(1,p(4,0),p(4,8),7,8,[w(h,3,3)],0),
    forall(member(W,[w(h,2,3),w(h,3,3),w(h,4,3),w(v,3,3)]),
           apply(S,wall(W),S,wall_conflict)),
    apply(S,wall(w(h,5,3)),_,ok).

test(vertical_conflicts) :-
    S=state(1,p(4,0),p(4,8),7,8,[w(v,3,3)],0),
    forall(member(W,[w(v,3,2),w(v,3,4),w(h,3,3)]),apply(S,wall(W),S,wall_conflict)),
    apply(S,wall(w(v,3,5)),_,ok).

test(outside_wall_and_empty_stock) :-
    S=state(1,p(4,0),p(4,8),0,8,[],0),
    apply(S,wall(w(v,8,0)),S,invalid_action),
    apply(S,wall(w(v,7,0)),S,no_walls).

test(trap_north_forbidden) :-
    S=state(2,p(0,0),p(4,8),7,8,[w(h,0,1)],0),
    apply(S,wall(w(v,1,0)),S,path_blocked),
    distance(1,p(0,0),[w(h,0,1)],_).

test(trap_south_forbidden) :-
    S=state(1,p(4,0),p(8,8),8,7,[w(h,7,6)],0),
    distance(2,p(8,8),[w(h,7,6)],_),
    apply(S,wall(w(v,6,7)),S,path_blocked).

test(only_gates_win_and_game_ends) :-
    S=state(1,p(2,7),p(4,3),8,8,[],0),
    apply(S,move(p(2,8)),state(_,_,_,_,_,_,0),ok),
    G=state(1,p(3,7),p(4,3),8,8,[],0),
    apply(G,move(p(3,8)),Won,ok),
    Won=state(2,p(3,8),p(4,3),8,8,[],1),
    apply(Won,move(p(4,2)),Won,finished),
    view(Won,View), assertion(View.moves == []).

test(bot_finds_winning_move) :-
    S=state(2,p(4,7),p(4,1),5,0,[],0),
    best_action(S,A),
    apply(S,A,state(_,_,_,_,_,_,2),ok).

test(bot_moves_from_opening) :-
    initial(S), apply(S,move(p(4,1)),Next,ok),
    best_action(Next,A), apply(Next,A,_,ok).

test(bot_breaks_a_repeated_position) :-
    S=state(2,p(4,0),p(4,7),0,0,[],0),
    Advance=move(p(4,6)),
    best_action(S,Advance),
    apply(S,Advance,Repeated,ok),
    apply(Repeated,move(p(3,0)),Left,ok),
    apply(Left,move(p(4,7)),Back,ok),
    apply(Back,move(p(4,0)),S,ok),
    Recent=[S,Repeated,Left,Back],
    best_action(S,Recent,Alternative),
    apply(S,Alternative,Next,ok),
    assertion(Next \== Repeated),
    quick_action(S,Recent,Quick),
    apply(S,Quick,QuickNext,ok),
    assertion(QuickNext \== Repeated).

test(bot_distinguishes_positions_with_the_same_destination) :-
    S=state(2,p(4,0),p(4,7),0,0,[],0),
    Recent=[state(1,p(3,0),p(4,6),0,0,[],0),
            state(2,p(4,0),p(4,6),0,0,[],0),
            state(1,p(4,0),p(4,6),0,0,[w(h,0,0)],0)],
    best_action(S,Recent,move(p(4,6))).

corridor(Walls) :-
    Walls=[w(h,1,2),w(h,3,2),w(h,5,2),w(h,0,3),w(h,2,3),w(h,4,3),
           w(v,0,2),w(v,1,1),w(v,1,3),w(v,3,3),w(v,6,3)].

test(bot_leaves_the_screenshot_corridor_while_opponent_moves) :-
    corridor(Walls),
    E4=state(2,p(3,6),p(4,3),5,0,Walls,0),
    best_action(E4,[],move(p(5,3))),
    apply(E4,move(p(5,3)),AfterF4,ok),
    apply(AfterF4,move(p(4,6)),F4,ok),
    best_action(F4,[E4,AfterF4],move(p(6,3))),
    apply(F4,move(p(6,3)),AfterG4,ok),
    apply(AfterG4,move(p(3,6)),G4,ok),
    best_action(G4,[E4,AfterF4,F4,AfterG4],move(p(6,4))),
    route_action(F4,move(p(6,3))),
    quick_action(F4,[E4,AfterF4],move(p(6,3))).

test(escape_keeps_a_wall_defense_against_immediate_win) :-
    S=state(2,p(4,7),p(4,3),0,1,[],0),
    best_action(S,[S],A),
    assertion(A=wall(_)),
    apply(S,A,Next,ok),
    view(Next,View),
    assertion(\+ (member(M,View.moves), M.y=:=8)).

:- end_tests(game).
