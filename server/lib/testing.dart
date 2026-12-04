/// Test support shared by server tests (S1–S4): fake clock, recording
/// outbox, simulated clients + driver, and the privacy auditor.
library;

export 'src/clock/fake_clock.dart';
export 'src/testing/privacy_auditor.dart';
export 'src/testing/recording_outbox.dart';
export 'src/testing/sim.dart';
