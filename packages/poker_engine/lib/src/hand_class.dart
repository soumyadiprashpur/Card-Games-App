/// Starting-hand classes (169 of them) and helpers on dense card ids.
library;

import 'preflop_table.dart';

/// The class index (0–168) of hole cards with ids [a] and [b]:
/// pairs `hi*13+hi`, suited `hi*13+lo`, offsuit `lo*13+hi`, where ranks are
/// 0 (deuce) … 12 (ace).
int handClassOf(int a, int b) {
  final ra = a >> 2, rb = b >> 2;
  final hi = ra > rb ? ra : rb, lo = ra > rb ? rb : ra;
  if (hi == lo) return hi * 13 + hi;
  return (a & 3) == (b & 3) ? hi * 13 + lo : lo * 13 + hi;
}

/// Fraction of starting hands at least as strong (0.005 = AA … 1.0 = worst).
double preflopPct(int a, int b) => preflopPercentile[handClassOf(a, b)];
