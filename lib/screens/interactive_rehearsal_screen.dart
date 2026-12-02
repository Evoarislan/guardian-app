import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../adapters/phone_sensor_adapter.dart';
import '../consent/consent.dart';
import '../rehearsal/device_alarm_service.dart';
import '../rehearsal/interactive_rehearsal.dart';
import '../rehearsal/proof_episodes.dart';
import '../rehearsal/scaled_scheduler.dart';
import '../widgets/honest_limits.dart';
import 'timeline_screen.dart';

/// The scale disclosure, shown on screen and asserted in tests.
String scaleDisclosure(int scale) =>
    'REHEARSAL TIME IS SCALED: 1 real second = $scale episode seconds. '
    'The engine still uses the canonical windows in episode time '
    '(${cancelWindowSeconds}s cancel window, ${ackTimeoutSeconds}s per-contact '
    'acknowledgment timeout), so here they last '
    '${cancelWindowSeconds ~/ scale} and ${ackTimeoutSeconds ~/ scale} real '
    'seconds. A full unacknowledged run takes about '
    '${(cancelWindowSeconds + syntheticKin.length * ackTimeoutSeconds) ~/ scale} '
    'real seconds. Timeline t+ offsets are episode seconds.';

/// One plain line saying what opened the episode and how it is labelled.
String triggerLabelLine(PhoneTrigger t) => t.isSimulated
    ? 'The TRIGGER (${t.type}) came from a SYNTHETIC accelerometer trace, '
          'not a real sensor (source=${t.source}, freshness=${t.freshness}).'
    : 'The TRIGGER (${t.type}) came from the phone sensor adapter '
          '(source=${t.source}, freshness=${t.freshness}).';

/// Interactive live rehearsal: the user drives one episode of the real
/// Dart engine in real time (scaled clock). Everything on this screen is
/// SIMULATED; dispatch is DISABLED and nothing is sent.
class InteractiveRehearsalScreen extends StatefulWidget {
  const InteractiveRehearsalScreen({super.key, this.create, this.sensorTrigger, this.autoStartManualSos = false});

  /// When set, the episode is opened by this phone-sensor trigger on
  /// arrival (same cancel-window flow, alarm and voice prompt).
  final PhoneTrigger? sensorTrigger;

  /// Start a wearer-initiated SOS on entry (still simulated in this build).
  final bool autoStartManualSos;

  /// Test seam (inject a fake-clock scheduler). Defaults to a real clock
  /// scaled by [defaultRehearsalScale].
  final InteractiveRehearsal Function()? create;

  @override
  State<InteractiveRehearsalScreen> createState() =>
      _InteractiveRehearsalScreenState();
}

class _InteractiveRehearsalScreenState
    extends State<InteractiveRehearsalScreen> {
  late InteractiveRehearsal _c;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _c = _make();
    final t = widget.sensorTrigger;
    if (t != null && _c.startFromPhoneTrigger(t)) {
      _startTicker();
    } else if (widget.autoStartManualSos && _c.startManualSos()) {
      _startTicker();
    }
  }

  InteractiveRehearsal _make() {
    final c = (widget.create ??
        () => InteractiveRehearsal(
          alarm: defaultAlarmService(),
          consent: context.getInheritedWidgetOfExactType<ConsentScope>()
              ?.notifier,
        ))();
    c.addListener(_onChange);
    return c;
  }

  void _onChange() {
    if (!mounted) return;
    setState(() {});
    if (_c.finished) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  void _start() {
    _c.simulateFall();
    _startTicker();
  }

  void _startTicker() {
    _ticker?.cancel();
    // Only refreshes the countdown text; the engine runs on its own timers.
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (mounted) setState(() {});
    });
  }

  void _again() {
    _ticker?.cancel();
    _ticker = null;
    _c.removeListener(_onChange);
    _c.dispose();
    setState(() => _c = _make());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _c.removeListener(_onChange);
    _c.dispose();
    super.dispose();
  }

  String _outcomeText() {
    final entries = _c.log.entries;
    switch (_c.outcome!) {
      case RehearsalOutcome.wearerCancelled:
        final during = entries
            .firstWhere((e) => e.type == 'wearer_cancelled')
            .data['duringState'];
        return "RESOLVED: wearer_cancelled. \"I'm OK\" was accepted during "
            '$during. Escalation stopped: a good outcome. The dispatcher '
            'was never invoked.';
      case RehearsalOutcome.acknowledged:
        final by = entries
            .firstWhere((e) => e.type == 'cascade_acknowledged')
            .data['contactId'];
        return 'RESOLVED: acknowledged by $by (SIMULATED kin acknowledgment, '
            'no real person was contacted). Escalation stopped. The '
            'dispatcher was never invoked.';
      case RehearsalOutcome.dispatchStepDisabled:
        return 'RESOLVED: cascade exhausted with no acknowledgment. The '
            'dispatch step was reached but is DISABLED: NOT SENT. No '
            'dispatch partner reference exists.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final scale = c.scheduler.scale;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Interactive rehearsal — SIMULATED',
          key: Key('interactive-title'),
        ),
        backgroundColor: const Color(0xFF263238),
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Container(
                  key: const Key('interactive-banner'),
                  padding: const EdgeInsets.all(12),
                  color: const Color(0xFFFFD600),
                  child: Text(
                    c.startedManually
                        ? 'WEARER-INITIATED SOS, SIMULATED. The manual SOS is running through the real Dart escalation engine. Kin notifications are mock (nothing is sent); dispatch is DISABLED (NOT SENT).'
                        : c.startedBy == null
                            ? 'INTERACTIVE REHEARSAL, SIMULATED. You are driving the real Dart engine in real time. Signals are simulated (source=simulator, freshness=simulated). Kin notifications are mock: nothing is sent. Dispatch is DISABLED (no transport): NOT SENT.'
                            : 'INTERACTIVE REHEARSAL. ${triggerLabelLine(c.startedBy!)} Everything after the trigger is still SIMULATED: kin notifications are mock (nothing is sent), the location is the simulator\\'s, and dispatch is DISABLED (no transport): NOT SENT.',
                    style: const TextStyle(
                      fontSize: 16,
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(12),
                  color: const Color(0xFFFF6D00),
                  child: Text(
                    scaleDisclosure(scale),
                    key: const Key('scale-disclosure'),
                    style: const TextStyle(
                      fontSize: 16,
                      color: Colors.black,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                _consentLine(c),
                const SizedBox(height: 8),
                _alarmLine(c),
                const SizedBox(height: 12),
                _controls(c, scale),
                if (c.started) _timeline(c, scale),
              ],
            ),
          ),
          const HonestLimitsBar(),
        ],
      ),
    );
  }

  Widget _consentLine(InteractiveRehearsal c) {
    final ok = c.consent.isGranted(ConsentRole.kin, ConsentDataClass.alerts);
    return Text(
      ok
          ? 'Consent: you have allowed kin to receive emergency alerts '
                '(local demo state). The cascade will notify kin (mock).'
          : 'Consent: you have NOT allowed kin to receive emergency alerts '
                '(local demo state). The cascade will SKIP kin and log '
                'consent_not_granted. Change it on the Consent screen.',
      key: const Key('rehearsal-consent-line'),
      style: TextStyle(
        fontSize: 16,
        color: ok ? Colors.white : const Color(0xFFFFD600),
      ),
    );
  }

  Widget _alarmLine(InteractiveRehearsal c) {
    final a = c.alarm;
    final state = a.isSounding ? 'ALARM ON' : 'Alarm off';
    return Text(
      '$state. ${a.description}'
      '${a.lastError == null ? '' : ' ERROR: ${a.lastError}'}',
      key: const Key('rehearsal-alarm-line'),
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.bold,
        color: a.lastError != null || !a.canProduceSound
            ? const Color(0xFFFF5252)
            : Colors.white,
      ),
    );
  }

  Widget _controls(InteractiveRehearsal c, int scale) {
    if (!c.started) {
      return Column(
        children: [
          const Text(
            'Nothing has happened yet. Press the button to play the simulated '
            'fall and open the cancel window.',
            key: Key('interactive-status'),
            style: TextStyle(fontSize: 18, color: Colors.white),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 80,
            child: ElevatedButton(
              key: const Key('rehearsal-start'),
              onPressed: _start,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFB71C1C),
                foregroundColor: Colors.white,
              ),
              child: const Text(
                'Simulate a fall (SIMULATED)',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      );
    }
    if (c.finished) {
      return Column(
        children: [
          Text(
            _outcomeText(),
            key: const Key('rehearsal-outcome'),
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 64,
            child: OutlinedButton(
              key: const Key('rehearsal-again'),
              onPressed: _again,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white),
              ),
              child: const Text(
                'Run another rehearsal',
                style: TextStyle(fontSize: 20),
              ),
            ),
          ),
        ],
      );
    }
    final left = c.remainingEpisodeSeconds ?? 0;
    final realLeft = (left / scale).ceil();
    final contact = c.currentContact;
    final what = c.inCancelWindow
        ? 'Cancel window open'
        : 'Cascade: waiting on ${contact?.id ?? 'kin'} to acknowledge';
    return Column(
      children: [
        Text(
          'Engine state: ${c.engine.state}',
          key: const Key('rehearsal-state'),
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        Text(
          '$what: $left episode seconds left (about $realLeft real seconds)',
          key: const Key('rehearsal-countdown'),
          style: const TextStyle(fontSize: 18, color: Colors.white),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 180,
          child: ElevatedButton(
            key: const Key('rehearsal-im-ok'),
            onPressed: c.canCancel ? c.imOk : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1B5E20),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
            ),
            child: const Text(
              "I'M OK",
              style: TextStyle(fontSize: 48, fontWeight: FontWeight.bold),
            ),
          ),
        ),
        if (c.inCascade && contact != null && c.currentContactSkipped) ...[
          const SizedBox(height: 12),
          Text(
            '${contact.id} was NOT contacted (consent_not_granted), so '
            'nobody can acknowledge. Waiting out the canonical '
            'acknowledgment timeout.',
            key: const Key('rehearsal-skipped-note'),
            style: const TextStyle(fontSize: 18, color: Color(0xFFFFD600)),
          ),
        ] else if (c.inCascade && contact != null) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 72,
            child: OutlinedButton(
              key: const Key('rehearsal-kin-ack'),
              onPressed: c.simulateKinAck,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFFD600),
                side: const BorderSide(color: Color(0xFFFFD600), width: 2),
              ),
              child: Text(
                'SIMULATED kin ack: ${contact.id} acknowledges\n'
                '(simulation control, not a real person)',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _timeline(InteractiveRehearsal c, int scale) {
    final run = c.snapshot();
    final ChainCheck check;
    if (c.finished) {
      check = verifyLiveRun(run);
    } else {
      final plain = run.log.verify();
      check = ChainCheck(
        plain.ok,
        plain.ok
            ? 'chain verified so far: ${run.log.entries.length} entries '
                  '(Dart EventLog.verify(), episode still running; the final '
                  'check against the closing anchor follows when it ends).'
            : 'CHAIN VERIFICATION FAILED at entry #${plain.failedAt} '
                  '(Dart EventLog.verify(), run in this app).',
      );
    }
    return RunCard(
      run: toProofRun(run, check.ok),
      cardKey: const Key('interactive-run'),
      verifyKey: const Key('interactive-verify'),
      verifyLine: check.text,
      verifyColor: check.ok ? const Color(0xFF69F0AE) : const Color(0xFFFF5252),
      outcome: c.finished
          ? 'Episode finished. Outcome is shown above the timeline.'
          : 'Episode in progress. Every row below was appended to the '
                'hash-chained log before its action.',
      timeNote:
          't+ offsets are EPISODE seconds (scaled clock, 1 real second '
          '= $scale episode seconds).',
    );
  }
}
