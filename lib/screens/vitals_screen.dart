import 'package:material_ui/material_ui.dart';

import '../adapters/health_package_source.dart';
import '../adapters/health_store.dart';
import '../adapters/health_store_adapter.dart';
import '../widgets/honest_limits.dart';

const String _noSimulatedNote =
    'No simulated values are shown here. Guardian shows a vitals value only '
    'when a real health store returned it.';

String storeDisplayName(String store) => switch (store) {
  'health_connect' => 'Health Connect',
  'healthkit' => 'HealthKit',
  'simulated' => 'SIMULATED',
  _ => store,
};

String typeDisplayName(String type) => switch (type) {
  'heart_rate' => 'Heart rate',
  'spo2' => 'Blood oxygen (SpO2)',
  'steps' => 'Steps today',
  'sleep' => 'Sleep (latest record)',
  _ => type,
};

String reasonText(String reason) => switch (reason) {
  'older_than_freshness_bound' => 'older than the freshness bound',
  'simulated_never_triggers' => 'simulated data never triggers',
  'timestamp_in_future' => 'its timestamp is in the future',
  'not_a_guardrail_type' => 'this type is context, not a guardrail',
  _ => reason,
};

String hhmm(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}';
}

/// Latest reading per type from the health store, each with its source
/// and age. Shows NO values when no real store is available.
class VitalsScreen extends StatefulWidget {
  const VitalsScreen({super.key, this.adapter, this.now});

  /// Test seam. Defaults to the real store on Android/iOS and an
  /// "unavailable" source elsewhere (no data, no simulation).
  final HealthStoreAdapter? adapter;
  final int Function()? now;

  @override
  State<VitalsScreen> createState() => _VitalsScreenState();
}

class _VitalsScreenState extends State<VitalsScreen> {
  late final HealthStoreAdapter _a;
  HealthSourceStatus? _status;
  Map<String, HealthObservation> _latest = const {};
  bool _loading = true;
  String? _note;

  int _now() => (widget.now ?? () => DateTime.now().millisecondsSinceEpoch)();

  @override
  void initState() {
    super.initState();
    _a =
        widget.adapter ??
        HealthStoreAdapter(source: defaultHealthSource(), now: widget.now);
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final st = await _a.status();
      final rows = st.available
          ? await _a.readObservations()
          : const <HealthObservation>[];
      if (!mounted) return;
      setState(() {
        _status = st;
        _latest = latestPerType(rows);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = HealthSourceStatus.unavailable('Read failed: $e');
        _latest = const {};
        _loading = false;
      });
    }
  }

  Future<void> _allow() async {
    final ok = await _a.requestPermissions();
    if (!mounted) return;
    setState(
      () => _note = ok
          ? 'The OS reported the permission request finished. On iOS this '
                'does not tell Guardian whether read access was granted: '
                'if nothing appears below, there may be no data or no access.'
          : 'The OS did not grant any health permission.',
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final st = _status;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Vitals from health store', key: Key('vitals-title')),
        backgroundColor: const Color(0xFF263238),
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (_loading)
                  const Text(
                    'Reading the health store...',
                    key: Key('vitals-loading'),
                    style: TextStyle(fontSize: 18, color: Colors.white),
                  )
                else if (st != null && !st.available)
                  _unavailable(st)
                else if (st != null)
                  _available(st),
                if (_note != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _note!,
                      key: const Key('vitals-note'),
                      style: const TextStyle(
                        fontSize: 15,
                        color: Color(0xFFFFD600),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  'Health-store data arrives in batches from the wearer\'s '
                  'watch or band through its companion app. It is never '
                  'real-time. A reading older than the freshness bound '
                  '(${_a.config.freshnessBoundMs ~/ 60000} min) is a digest '
                  'item and can never start an escalation. In this build no '
                  'vitals threshold rule exists, so no vitals reading can '
                  'start an escalation at all.',
                  key: const Key('vitals-limits'),
                  style: const TextStyle(fontSize: 14, color: Colors.white70),
                ),
                const SizedBox(height: 8),
                Text(
                  'Settings: freshnessBoundMs='
                  '${_a.config.freshnessBoundMs}, readWindowMs='
                  '${_a.config.readWindowMs}',
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
                const Text(
                  'NOT VERIFIED in this build: no real Health Connect or '
                  'HealthKit read has been run on a device.',
                  key: Key('vitals-not-verified'),
                  style: TextStyle(fontSize: 13, color: Colors.white70),
                ),
              ],
            ),
          ),
          const HonestLimitsBar(),
        ],
      ),
    );
  }

  Widget _unavailable(HealthSourceStatus st) {
    return Container(
      key: const Key('vitals-unavailable'),
      padding: const EdgeInsets.all(12),
      color: const Color(0xFFFFD600),
      child: Text(
        'NO HEALTH STORE AVAILABLE. ${st.reason}\n$_noSimulatedNote',
        style: const TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.bold,
          color: Colors.black,
        ),
      ),
    );
  }

  Widget _available(HealthSourceStatus st) {
    final now = _now();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const Key('vitals-banner'),
          padding: const EdgeInsets.all(12),
          color: const Color(0xFF263238),
          child: Text(
            'Reading ${storeDisplayName(st.store ?? '')}. Every value is '
            'FETCHED from the store, with its age. Nothing here is live.',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          key: const Key('vitals-allow'),
          onPressed: _allow,
          child: const Text('Allow health access'),
        ),
        OutlinedButton(
          key: const Key('vitals-refresh'),
          onPressed: _load,
          child: const Text('Refresh'),
        ),
        for (final type in healthContractTypes) _row(type, now),
      ],
    );
  }

  Widget _row(String type, int now) {
    final o = _latest[type];
    if (o == null) {
      return Container(
        key: Key('vitals-row-$type'),
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(border: Border.all(color: Colors.white38)),
        child: Text(
          '${typeDisplayName(type)}: no reading returned (no data, or no '
          'permission).',
          style: const TextStyle(fontSize: 16, color: Colors.white70),
        ),
      );
    }
    final a = assessReading(o, nowMs: now, config: _a.config);
    final stale = a.use == ReadingUse.digestOnly;
    final sim = a.freshness == 'simulated';
    final value = o.value is double
        ? (o.value as double).toStringAsFixed(1)
        : '${o.value}';
    return Container(
      key: Key('vitals-row-$type'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(
          color: stale ? const Color(0xFFFFD600) : const Color(0xFF69F0AE),
          width: 2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${typeDisplayName(type)}: $value ${o.unit}'
            '${sim ? '  (SIMULATED)' : ''}',
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          Text(
            'source: ${storeDisplayName(o.source)}'
            '${o.deviceLabel.isEmpty ? '' : ' (${o.deviceLabel})'}',
            style: const TextStyle(fontSize: 15, color: Colors.white),
          ),
          Text(
            '${a.freshness}, ${formatAge(a.ageMs)} '
            '(observed at ${hhmm(o.ts)})',
            key: Key('vitals-age-$type'),
            style: const TextStyle(fontSize: 15, color: Colors.white),
          ),
          Text(
            stale
                ? 'DIGEST ONLY: ${reasonText(a.reason)}. Cannot start an '
                      'escalation.'
                : 'Within the freshness bound. No threshold rule exists in '
                      'this build, so it starts nothing.',
            key: Key('vitals-use-$type'),
            style: TextStyle(
              fontSize: 14,
              color: stale ? const Color(0xFFFFD600) : Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}
