// Phone-sensor detection settings: the ONE place every threshold lives.
//
// HONESTY (steering/safety-and-honesty.md): these are wearer-level
// settings, not medical findings, and they are NOT clinically validated.
// The starting values below were fixed BEFORE the synthetic test traces
// were written and have not been adjusted to make any trace or demo
// pass. If a value is ever changed, the before/after must be disclosed
// in the session result file. Guardian is not a medical device.

class PhoneSensorConfig {
  const PhoneSensorConfig({
    this.freeFallThresholdG = 0.5,
    this.freeFallMinMs = 80,
    this.impactThresholdG = 2.5,
    this.impactWithinMsOfFreeFall = 1000,
    this.impactSettleMs = 500,
    this.stillnessWindowMs = 3000,
    this.stillnessToleranceG = 0.15,
    this.maxSampleGapMs = 500,
    this.inactivityMs = 20 * 60 * 1000,
    this.motionToleranceG = 0.08,
    this.inactivityMaxGapMs = 10 * 1000,
    this.checkInPromptGraceMs = 30 * 60 * 1000,
    this.missedCheckInEscalates = false,
  });

  // --- Hard-fall signature: free-fall -> impact -> stillness --------

  /// A sample whose vector magnitude is BELOW this (in g) is free-fall.
  final double freeFallThresholdG;

  /// Free-fall must last at least this long (ms) to count.
  final int freeFallMinMs;

  /// A sample whose magnitude is AT OR ABOVE this (in g) is an impact.
  final double impactThresholdG;

  /// The impact must arrive within this many ms after free-fall ends.
  final int impactWithinMsOfFreeFall;

  /// After the impact, ignore this long (ms) for settling/bounce before
  /// judging stillness.
  final int impactSettleMs;

  /// After settling, the phone must stay still for this long (ms).
  final int stillnessWindowMs;

  /// "Still" = magnitude within this many g of 1 g.
  final double stillnessToleranceG;

  /// A gap between samples longer than this (ms) breaks a pending fall
  /// candidate: stillness cannot be claimed over missing data.
  final int maxSampleGapMs;

  // --- Inactivity / long-lie ----------------------------------------

  /// No meaningful motion for this long (ms) is a possible long lie.
  /// Default 20 minutes (docs/ARCHITECTURE.md section 4).
  final int inactivityMs;

  /// "Motion" = magnitude deviating more than this many g from 1 g.
  final double motionToleranceG;

  /// A gap between samples longer than this (ms) means the sensor was
  /// not watching (app suspended): stillness is NOT assumed across it;
  /// the inactivity clock restarts after the gap.
  final int inactivityMaxGapMs;

  // --- Missed check-in ----------------------------------------------

  /// How long (ms) the soft prompt waits for an answer before the
  /// check-in counts as missed.
  final int checkInPromptGraceMs;

  /// Wearer policy. false (default, per ARCHITECTURE section 4): a missed
  /// check-in is the lowest tier, a digest flag only, never a cascade.
  /// true: a missed check-in also opens the cancel window.
  final bool missedCheckInEscalates;

  /// Every value, for display and for the result file.
  Map<String, Object> toJson() => {
    'freeFallThresholdG': freeFallThresholdG,
    'freeFallMinMs': freeFallMinMs,
    'impactThresholdG': impactThresholdG,
    'impactWithinMsOfFreeFall': impactWithinMsOfFreeFall,
    'impactSettleMs': impactSettleMs,
    'stillnessWindowMs': stillnessWindowMs,
    'stillnessToleranceG': stillnessToleranceG,
    'maxSampleGapMs': maxSampleGapMs,
    'inactivityMs': inactivityMs,
    'motionToleranceG': motionToleranceG,
    'inactivityMaxGapMs': inactivityMaxGapMs,
    'checkInPromptGraceMs': checkInPromptGraceMs,
    'missedCheckInEscalates': missedCheckInEscalates,
  };
}
