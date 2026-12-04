// Generates fixtures/qa-*.json (device QA positions) from the engine.
// Run from the repo root (see README.md):
//   C:\src\flutter\bin\dart --packages=packages/engine_29/.dart_tool/package_config.json tool/deviceqa/device-fixtures.dart tool/deviceqa/fixtures
import 'dart:convert';
import 'dart:io';
import 'package:engine_29/engine_29.dart';

const s=Seats.south,e=Seats.east,n=Seats.north,w=Seats.west;
typedef Position = ({MatchState state, List<GameAction> log});

Position start(int seed) => (
  state: Engine.newMatch(matchSeed:seed,firstDealer:w),
  log: const <GameAction>[],
);

Position act(Position p, Move m) {
  final a = GameAction(
    seat: p.state.turn!, move: m, actionId: 'qa-${p.state.stateVersion}',
    expectedVersion: p.state.stateVersion,
  );
  final result = Engine.apply(p.state,a);
  if (result is Rejected) throw StateError(result.reason);
  return (state:(result as Accepted).state,log:[...p.log,a]);
}

Position auction(int seed, int bidder) {
  var p = start(seed);
  if (bidder == e) p = act(p,const PassMove());
  p = act(p,const BidMove(16));
  while (p.state.phase == Phase.auction) { p=act(p,const PassMove()); }
  return p;
}

Position deal(int seed,int bidder,TrumpChoice choice) {
  var p=act(auction(seed,bidder), ChooseTrumpMove(choice));
  while (p.state.phase == Phase.doubleOpp) p=act(p,const NoDoubleMove());
  return p;
}

bool humanCall(Position p) => p.state.turn == s &&
  Engine.legalActions(p.state,s).contains(const CallRevealMove());
bool humanForced(Position p) {
  final st=p.state;
  return st.turn==s && st.faceDown!=null &&
    Engine.legalActions(st,s).contains(PlayCardMove(st.faceDown!));
}

Position? findIn(Position p, bool Function(Position) match) {
  for(var i=0;i<40 && p.state.phase==Phase.play;i++){
    if(match(p)) return p;
    final st=p.state;
    final options=Engine.legalActions(st,st.turn!);
    final proposed=botAction(st,const EasyBot()).move;
    p=act(p, proposed is CallRevealMove ?
      options.firstWhere((m)=>m is PlayCardMove):proposed);
  }
  return null;
}

Position search(int bidder,TrumpChoice choice,bool Function(Position) match){
  for(var seed=1;seed<=400;seed++){
    final p=findIn(deal(seed,bidder,choice),match);
    if(p!=null) return p;
  }
  throw StateError('No scenario for $bidder $choice');
}

void write(String dir,String name,Position p,{String difficulty='easy'}){
  final st=p.state;
  File('$dir/$name.json').writeAsStringSync(jsonEncode({
    'format':2,'state':st.toJson(),'log':p.log.map((a)=>a.toJson()).toList(),
    'acknowledgedHand':0,'difficulty':difficulty,'humanSeat':s,
    'statsRecorded':false,
  }));
  print('$name seed ${st.matchSeed}: ${st.phase.name} v${st.stateVersion} turn ${st.turn} '+
    'trick ${st.trickNumber} hand ${st.hands[s].length} choice ${st.trumpChoice} '+
    'legal ${Engine.legalActions(st,st.turn!)}');
}

void main(List<String> args){
  final dir=args.first;
  write(dir,'qa-picker',auction(8,s));
  write(dir,'qa-private-spades',search(s,TrumpChoice.spades,(p) =>
    p.state.turn==s && !p.state.trumpRevealed && p.state.trickNumber==1));
  write(dir,'qa-public-hearts',search(e,TrumpChoice.hearts,(p) =>
    humanCall(p) && p.state.hands[s].any((c)=>c.suit==Suit.hearts)));
  write(dir,'qa-joker',search(e,TrumpChoice.joker,humanCall));
  write(dir,'qa-forced-seventh',search(s,TrumpChoice.seventhCard,humanForced));
  write(dir,'qa-hard-opening',start(42),difficulty:'hard');
  write(dir,'qa-hold-duel',act(act(start(42),const BidMove(16)),const BidMove(17)));
  write(dir,'qa-hard-auction',act(start(42),const BidMove(16)),difficulty:'hard');
  write(dir,'qa-easy-auction',act(start(42),const BidMove(16)),difficulty:'easy');
  write(dir,'qa-skip',search(e,TrumpChoice.hearts,(p) =>
    p.state.turn==s && Engine.canSkip(p.state) && p.state.completedTricks.isNotEmpty));
  write(dir,'qa-bot-reveal',search(s,TrumpChoice.spades,(p){
    final st=p.state;
    return (st.turn==e || st.turn==w) && botAction(st,const MediumBot()).move is CallRevealMove;
  }));
}

