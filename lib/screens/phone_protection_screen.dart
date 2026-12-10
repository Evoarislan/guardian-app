import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../adapters/accel_sources.dart';
import '../adapters/android_monitoring_service.dart';
import '../adapters/checkin_scheduler.dart';
import '../adapters/phone_sensor_adapter.dart';
import '../adapters/protections.dart';
import '../widgets/honest_limits.dart';
import 'interactive_rehearsal_screen.dart';

/// "Which protections are active on this phone", the phone sensor
/// adapter's status, and its detection settings. Sensing runs only while
/// this screen is open (stated on screen). When the adapter fires a
/// cascade-tier trigger, the interactive rehearsal opens with the same
/// cancel window, alarm and voice prompt.
class PhoneProtectionScreen extends StatefulWidget {
  const PhoneProtectionScreen({super.key, this.adapter, this.os});

  /// Test seam. Defaults to the real sensor on Android/iOS and a
  /// labelled synthetic source anywhere else.
  final PhoneSensorAdapter? adapter;
  final PhoneOs? os;

  @override
  State<PhoneProtectionScreen> createState() => _PhoneProtectionScreenState();
}

class _PhoneProtectionScreenState extends State<PhoneProtectionScreen>
    with WidgetsBindingObserver {
  late final PhoneSensorAdapter _a;
  late final bool _ownsAdapter;
  late final PhoneOs _os;
  Timer? _refresh;
  String? _digestNote;
  PhoneTrigger? _last;
  bool _opening = false;
  bool _appPaused = false;
  bool _checkInCancelledByLifecycle = false;
  bool _androidServiceEnabledByThisSession = false;
  bool _androidServiceBusy = false;
  String? _androidServiceError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ownsAdapter = widget.adapter == null;
    _a = widget.adapter ?? PhoneSensorAdapter(source: defaultAccelSource());
    _os = widget.os ?? currentPhoneOs();
    _a.onTrigger(_onTrigger);
    _a.start();
    // Re-read counters (samples received, check-in state) a few times/s.
    _refresh = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _appPaused = false;
        _a.start();
        break;
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        _appPaused = true;
        if (_a.checkIn.state == CheckInState.waiting ||
            _a.checkIn.state == CheckInState.softPrompt) {
          _checkInCancelledByLifecycle = true;
        }
        _a.stop();
        break;
    }
    setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refresh?.cancel();
    if (_ownsAdapter) _a.stop();
    super.dispose();
  }

  void _onTrigger(PhoneTrigger t) {
    if (!mounted) return;
    setState(() {
      _last = t;
      if (!t.feedsEngine) {
        _digestNote =
            'Missed check-in recorded as a DIGEST FLAG only (in memory; '
            'no kin digest is built, nothing was sent). It did not open a '
            'cancel window.';
      }
    });
    if (t.feedsEngine && !_opening) {
      _opening = true;
      Navigator.of(context)
          .push<void>(
            MaterialPageRoute<void>(
              builder: (_) => InteractiveRehearsalScreen(sensorTrigger: t),
            ),
          )
          .whenComplete(() => _opening = false);
    }
  }

  Future<void> _setAndroidService(bool enabled) async {
    if (_androidServiceBusy) return;
    setState(() {
      _androidServiceBusy = true;
      _androidServiceError = null;
    });
    try {
      if (enabled) {
        await AndroidMonitoringService.start();
      } else {
        await AndroidMonitoringService.stop();
      }
      if (!mounted) return;
      setState(() => _androidServiceEnabledByThisSession = enabled);
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() => _androidServiceError = error.message ?? error.code);
    } on UnsupportedError catch (error) {
      if (!mounted) return;
      setState(() => _androidServiceError = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _androidServiceError = error.toString());
    } finally {
      if (mounted) setState(() => _androidServiceBusy = false);
    }
  }

  Future<void> _pickCheckIn() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 9, minute: 0),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _a.checkIn.expectDaily(picked.hour * 60 + picked.minute);
      _checkInCancelledByLifecycle = false;
    });
  }

  String _hhmm(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
      '${(minutes % 60).toString().padLeft(2, '0')}';

  Color _levelColor(ProtectionLevel l) => switch (l) {
    ProtectionLevel.active => const Color(0xFF69F0AE),
    ProtectionLevel.limited => const Color(0xFFFFD600),
    ProtectionLevel.inactive => const Color(0xFFFF5252),
  };

  @override
  Widget build(BuildContext context) {
    final src = _a.source;
    final protections = buildProtections(
      os: _os,
      sensorIsReal: src.isLive,
      sensorRunning: _a.running && !_appPaused,
      samplesReceived: _a.samplesReceived,
      checkInArmed:
          _a.checkIn.state == CheckInState.waiting ||
          _a.checkIn.state == CheckInState.softPrompt,
    );
    final synthetic = src is SyntheticAccelSource;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Phone protection', key: Key('protection-title')),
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
                  key: const Key('sensor-source-banner'),
                  padding: const EdgeInsets.all(12),
                  color: src.isLive
                      ? const Color(0xFF263238)
                      : const Color(0xFFFFD600),
                  child: Text(
                    '${src.description}. Platform: ${osName(_os)}. '
                    'Samples received: ${_a.samplesReceived}.'
                    '${_appPaused || !_a.running ? ' APP NOT WATCHING — sensor monitoring is paused.' : ' Sensor stream subscribed.'}'
                    '${_a.sourceEnded ? ' SENSOR STREAM ENDED — protection is stopped.' : ''}'
                    '${_a.lastError == null ? '' : ' SENSOR ERROR: ${_a.lastError}'}',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: src.isLive ? Colors.white : Colors.black,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Which protections are active on this phone',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                for (final p in protections) _protectionCard(p),
                const SizedBox(height: 8),
                _checkInSection(),
                if (_os == PhoneOs.android) ...[
                  const SizedBox(height: 12),
                  _androidServiceSection(),
                ],
                if (synthetic) ...[
                  const SizedBox(height: 12),
                  _simulationControls(src),
                ],
                if (_last != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Last trigger: ${_last!.type} (source=${_last!.source}, '
                    'freshness=${_last!.freshness}, tier=${_last!.tier.name})',
                    key: const Key('last-trigger'),
                    style: const TextStyle(fontSize: 16, color: Colors.white),
                  ),
                ],
                if (_digestNote != null)
                  Text(
                    _digestNote!,
                    key: const Key('digest-note'),
                    style: const TextStyle(
                      fontSize: 16,
                      color: Color(0xFFFFD600),
                    ),
                  ),
                const SizedBox(height: 12),
                _settings(),
                const SizedBox(height: 12),
                const Text(
                  'LIFECYCLE LIMIT: sensor monitoring stops whenever this '
                  'screen is backgrounded or the app is inactive, and restarts '
                  'only when the app resumes. Check-in timers are also cancelled '
                  'when monitoring stops; set them again after returning. '
                  'NOT DONE: background fall classification, SOS handoff, real-phone drop '
                  'test, or validation against a real person or phone.',
                  key: Key('not-done-note'),
                  style: TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ],
            ),
          ),
          const HonestLimitsBar(),
        ],
      ),
    );
  }

  Widget _protectionCard(Protection p) {
    return Container(
      key: Key('protection-${p.id}'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: _levelColor(p.level), width: 2),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            p.name,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          Text(
            p.summary,
            style: TextStyle(fontSize: 16, color: _levelColor(p.level)),
          ),
          Text(
            p.limits,
            style: const TextStyle(fontSize: 14, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _checkInSection() {
    final c = _a.checkIn;
    final String status;
    switch (c.state) {
      case CheckInState.idle:
        status = 'No check-in is being watched.';
      case CheckInState.waiting:
        final m = c.dailyMinutesOfDay;
        status =
            'Watching for a check-in'
            '${m == null ? '' : ' every day at ${_hhmm(m)}'}.';
      case CheckInState.softPrompt:
        status =
            'Check-in time has passed: SOFT PROMPT. Tap "Check in" to say '
            "you're OK.";
      case CheckInState.missed:
        status = 'Check-in missed.';
    }
    return Container(
      padding: const EdgeInsets.all(12),
      color: const Color(0xFF1C2A30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status,
            key: const Key('checkin-status'),
            style: const TextStyle(fontSize: 16, color: Colors.white),
          ),
          if (_checkInCancelledByLifecycle) ...[
            const SizedBox(height: 6),
            const Text(
              'CHECK-IN TIMER CANCELLED: Guardian stopped its in-app timer '
              'when the app became inactive. Set the daily check-in time '
              'again; no background reminder or missed-check-in monitoring '
              'was running while the app was away.',
              key: Key('checkin-lifecycle-warning'),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: Color(0xFFFFD600),
              ),
            ),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('checkin-set'),
                  onPressed: _pickCheckIn,
                  child: const Text('Set daily check-in time'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: const Key('checkin-now'),
                  onPressed: () => setState(_a.checkIn.checkIn),
                  child: const Text("Check in (I'm OK)"),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _androidServiceSection() {
    return Container(
      key: const Key('android-service-foundation'),
      padding: const EdgeInsets.all(12),
      color: const Color(0xFF1C2A30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Android background-service foundation (experimental)',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'This opt-in starts a persistent Android foreground service that '
            'subscribes to the accelerometer. It does NOT run Guardian’s fall '
            'detector, check-ins, cancel countdown, or contact escalation. '
            'The in-app detector above still pauses when Guardian is backgrounded. '
            'Do not rely on this foundation for personal safety.',
            style: TextStyle(fontSize: 14, color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  _androidServiceEnabledByThisSession
                      ? 'Service start requested this session'
                      : 'Service not started by this screen',
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              if (_androidServiceBusy)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                OutlinedButton(
                  key: const Key('android-service-toggle'),
                  onPressed: () => _setAndroidService(
                    !_androidServiceEnabledByThisSession,
                  ),
                  child: Text(
                    _androidServiceEnabledByThisSession
                        ? 'Stop service'
                        : 'Start service',
                  ),
                ),
            ],
          ),
          if (_androidServiceError != null)
            Text(
              'Service error: $_androidServiceError',
              key: const Key('android-service-error'),
              style: const TextStyle(color: Color(0xFFFF8A80), fontSize: 14),
            ),
          const Text(
            'Status is local to this screen session; reopening the app does '
            'not verify whether Android restarted or stopped the service.',
            style: TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ],
      ),
    );
  }

  Widget _simulationControls(AccelSource src) {
    final s = src as SyntheticAccelSource;
    return Container(
      key: const Key('simulation-controls'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFFFD600), width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'SIMULATION (not a real sensor): plays a SYNTHETIC, hand-built '
            'accelerometer trace through the real detector. It shows the '
            'flow; it does not show that a real phone would detect a fall.',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: Color(0xFFFFD600),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('simulate-fall-trace'),
            onPressed: () {
              s.play(
                syntheticFallTrace(
                  startTs: DateTime.now().millisecondsSinceEpoch,
                ),
              );
              setState(() {});
            },
            child: const Text('Play SYNTHETIC fall trace (SIMULATED)'),
          ),
          OutlinedButton(
            key: const Key('simulate-walking-trace'),
            onPressed: () {
              s.play(
                syntheticWalkingTrace(
                  startTs: DateTime.now().millisecondsSinceEpoch,
                ),
              );
              setState(() {});
            },
            child: const Text(
              'Play SYNTHETIC walking trace (SIMULATED, must not trigger)',
            ),
          ),
        ],
      ),
    );
  }

  Widget _settings() {
    final j = _a.config.toJson();
    return Column(
      key: const Key('detection-settings'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Detection settings (wearer settings, not medical findings)',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        for (final e in j.entries)
          Text(
            '${e.key}: ${e.value}',
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
      ],
    );
  }
}
