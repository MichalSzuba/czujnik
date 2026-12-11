import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'models.dart';

void main() => runApp(const CzujnikApp());

class CzujnikApp extends StatelessWidget {
  const CzujnikApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Czujnik drgań',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF168A73),
          brightness: Brightness.light,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF168A73),
          brightness: Brightness.dark,
        ),
      ),
      home: const SensorHome(),
    );
  }
}

class SensorHome extends StatefulWidget {
  const SensorHome({super.key});

  @override
  State<SensorHome> createState() => _SensorHomeState();
}

class _SensorHomeState extends State<SensorHome> with WidgetsBindingObserver {
  static const MethodChannel _nativeChannel =
      MethodChannel('czujnik/preferences');

  final http.Client _client = http.Client();
  Timer? _timer;
  String _baseUrl = 'http://192.168.4.1';
  ServerStatus? _status;
  List<SensorNode> _nodes = [];
  SensorNode? _selected;
  String _selectedAxis = 'x';
  final Map<String, Spectrum> _spectra = {};
  int _tab = 0;
  int _failures = 0;
  bool _running = true;
  bool _loading = false;
  String? _error;
  DateTime _lastSpectrumRequest = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, String> _aliases = {};
  final Map<String, List<FlSpot>> _trends = {};
  final Map<String, List<FlSpot>> _magnitudeTrends = {};
  final Map<String, int> _lastFrameId = {};
  final Map<String, List<Map<String, dynamic>>> _history = {};
  final List<String> _alarmEvents = [];
  double _rmsLimitG = 2.0;
  double _peakLimitG = 5.0;
  double _temperatureLimitC = 70.0;
  double _batteryLimitPercent = 20.0;
  double _dominantLimitHz = 1000.0;
  int _trendWindowMinutes = 5;
  String _objectName = '';
  String _measurementLocation = '';
  String _measurementConditions = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadAliases();
    _loadSettings();
    _loadHistory();
    _ensureWifi();
    _startPolling();
  }

  Future<void> _ensureWifi() async {
    try {
      await _nativeChannel.invokeMethod<bool>('ensureWifi');
    } on MissingPluginException {
      // Desktop platforms do not expose Android network binding.
    } on PlatformException {
      // Polling will report the connection state to the user.
    }
  }

  Future<void> _loadAliases() async {
    try {
      final value = await _nativeChannel.invokeMethod<String>('loadAliases');
      if (value == null) return;
      final decoded = json.decode(value);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          _aliases[entry.key.toString()] = entry.value.toString();
        }
        if (mounted) setState(() {});
      }
    } on MissingPluginException {
      // Desktop platforms do not expose this Android preference channel.
    } on PlatformException {
      // Keep aliases only for the current session if storage is unavailable.
    }
  }

  Future<void> _saveAliases() async {
    try {
      await _nativeChannel.invokeMethod<void>(
        'saveAliases',
        json.encode(_aliases),
      );
    } on MissingPluginException {
      // Desktop platforms do not expose this Android preference channel.
    } on PlatformException {
      // Keep aliases only for the current session if storage is unavailable.
    }
  }

  Future<void> _loadSettings() async {
    try {
      final value = await _nativeChannel.invokeMethod<String>('loadSettings');
      if (value == null || value.isEmpty) return;
      final jsonValue = json.decode(value);
      if (jsonValue is! Map) return;
      _baseUrl = jsonValue['baseUrl']?.toString() ?? _baseUrl;
      _rmsLimitG = (jsonValue['rmsLimitG'] as num?)?.toDouble() ?? _rmsLimitG;
      _peakLimitG = (jsonValue['peakLimitG'] as num?)?.toDouble() ?? _peakLimitG;
      _temperatureLimitC =
          (jsonValue['temperatureLimitC'] as num?)?.toDouble() ??
              _temperatureLimitC;
      _batteryLimitPercent =
          (jsonValue['batteryLimitPercent'] as num?)?.toDouble() ??
              _batteryLimitPercent;
      _dominantLimitHz =
          (jsonValue['dominantLimitHz'] as num?)?.toDouble() ??
              _dominantLimitHz;
      _trendWindowMinutes =
          (jsonValue['trendWindowMinutes'] as num?)?.toInt() ??
              _trendWindowMinutes;
      _objectName = jsonValue['objectName']?.toString() ?? '';
      _measurementLocation =
          jsonValue['measurementLocation']?.toString() ?? '';
      _measurementConditions =
          jsonValue['measurementConditions']?.toString() ?? '';
      if (mounted) setState(() {});
    } on MissingPluginException {
      // Desktop platforms do not expose Android preferences.
    } on PlatformException {
      // Settings remain in memory.
    }
  }

  Future<void> _saveSettings() async {
    final value = json.encode({
      'baseUrl': _baseUrl,
      'rmsLimitG': _rmsLimitG,
      'peakLimitG': _peakLimitG,
      'temperatureLimitC': _temperatureLimitC,
      'batteryLimitPercent': _batteryLimitPercent,
      'dominantLimitHz': _dominantLimitHz,
      'trendWindowMinutes': _trendWindowMinutes,
      'objectName': _objectName,
      'measurementLocation': _measurementLocation,
      'measurementConditions': _measurementConditions,
    });
    try {
      await _nativeChannel.invokeMethod<void>('saveSettings', value);
    } on MissingPluginException {
      // Desktop platforms do not expose Android preferences.
    } on PlatformException {
      // Settings remain in memory.
    }
  }

  Future<void> _loadHistory() async {
    try {
      final value =
          await _nativeChannel.invokeMethod<String>('loadHistory');
      if (value == null || value.isEmpty) return;
      final decoded = json.decode(value);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final samples = entry.value;
        if (samples is! List) continue;
        final parsed = samples
            .whereType<Map>()
            .map((sample) => Map<String, dynamic>.from(sample))
            .toList();
        _history[entry.key.toString()] = parsed;
        for (final sample in parsed) {
          final time = (sample['time'] as num?)?.toDouble();
          final rms = (sample['rms'] as num?)?.toDouble();
          final magnitude =
              (sample['magnitude'] as num?)?.toDouble();
          if (time == null || rms == null) continue;
          _trends
              .putIfAbsent(entry.key.toString(), () => <FlSpot>[])
              .add(FlSpot(time, rms));
          if (magnitude != null) {
            _magnitudeTrends
                .putIfAbsent(entry.key.toString(), () => <FlSpot>[])
                .add(FlSpot(time, magnitude));
          }
        }
      }
      if (mounted) setState(() {});
    } on MissingPluginException {
      // Desktop platforms do not expose Android preferences.
    } on PlatformException {
      // History remains in memory.
    }
  }

  Future<void> _saveHistory() async {
    try {
      await _nativeChannel.invokeMethod<void>(
        'saveHistory',
        json.encode(_history),
      );
    } on MissingPluginException {
      // Desktop platforms do not expose Android preferences.
    } on PlatformException {
      // History remains in memory.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _saveHistory();
    _saveSettings();
    _client.close();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _running = state == AppLifecycleState.resumed;
  }

  void _startPolling() {
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (_running && !_loading) _poll();
    });
  }

  Future<http.Response> _get(String path) {
    return _client
        .get(Uri.parse('$_baseUrl$path'),
            headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 3));
  }

  Future<void> _poll() async {
    _loading = true;
    try {
      if (_failures >= 3) {
        final statusResponse = await _get('/api/status');
        if (statusResponse.statusCode != 200) throw Exception('status');
        final status =
            ServerStatus.fromJson(jsonObject(utf8.decode(statusResponse.bodyBytes)));
        if (status.firmware != 'accel-server') throw Exception('wrong server');
        _failures = 0;
      }

      final response = await _get('/api/nodes');
      if (response.statusCode != 200) throw Exception('node list');
      final body = jsonObject(utf8.decode(response.bodyBytes));
      final nodes = (body['nodes'] as List? ?? const [])
          .map((item) =>
              SensorNode.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();

      final statusResponse = await _get('/api/status');
      if (statusResponse.statusCode == 200) {
        _status = ServerStatus.fromJson(
          jsonObject(utf8.decode(statusResponse.bodyBytes)),
        );
      }

      final now = DateTime.now();
      for (final node in nodes) {
        final metrics = node.metrics;
        if (node.mac.isNotEmpty && metrics != null && node.online) {
          final previous = _lastFrameId[node.mac];
          if (previous != metrics.frameId) {
            final points = _trends.putIfAbsent(node.mac, () => <FlSpot>[]);
            points.add(FlSpot(now.millisecondsSinceEpoch.toDouble(),
                metrics.rmsTotal / 9.80665));
            if (points.length > 120) points.removeAt(0);

            final staticSquare = math.pow(metrics.x.mean, 2) +
                math.pow(metrics.y.mean, 2) +
                math.pow(metrics.z.mean, 2);
            final dynamicSquare = math.pow(metrics.x.rms, 2) +
                math.pow(metrics.y.rms, 2) +
                math.pow(metrics.z.rms, 2);
            final magnitude =
                math.sqrt(staticSquare + dynamicSquare) / 9.80665;
            final magnitudePoints =
                _magnitudeTrends.putIfAbsent(node.mac, () => <FlSpot>[]);
            magnitudePoints.add(FlSpot(
              now.millisecondsSinceEpoch.toDouble(),
              magnitude,
            ));
            if (magnitudePoints.length > 120) magnitudePoints.removeAt(0);
            final history = _history.putIfAbsent(
              node.mac,
              () => <Map<String, dynamic>>[],
            );
            history.add({
              'time': now.millisecondsSinceEpoch,
              'frameId': metrics.frameId,
              'rms': metrics.rmsTotal / 9.80665,
              'magnitude': magnitude,
              'rmsX': metrics.x.rms / 9.80665,
              'rmsY': metrics.y.rms / 9.80665,
              'rmsZ': metrics.z.rms / 9.80665,
              'meanX': metrics.x.mean / 9.80665,
              'meanY': metrics.y.mean / 9.80665,
              'meanZ': metrics.z.mean / 9.80665,
              'peakX': metrics.x.peak / 9.80665,
              'peakY': metrics.y.peak / 9.80665,
              'peakZ': metrics.z.peak / 9.80665,
              'dominantX': metrics.x.dominantFrequencyHz,
              'dominantY': metrics.y.dominantFrequencyHz,
              'dominantZ': metrics.z.dominantFrequencyHz,
              'validSamples': metrics.validSamples,
              'windowSize': metrics.windowSize,
              'qualityFlags': metrics.qualityFlags,
              'batteryPercent': node.status?.batteryPercent,
              'temperatureC': node.status?.temperatureC,
              'lostSamples': node.status?.lostSamples,
            });
            if (history.length > 5000) history.removeAt(0);
            if (history.length % 50 == 0) _saveHistory();
            _checkThresholds(node, metrics);
            _lastFrameId[node.mac] = metrics.frameId;
          }
        }
      }

      if (_selected != null) {
        final current = nodes.where((node) => node.mac == _selected!.mac).firstOrNull;
        if (current != null) _selected = current;
      }
      if (_selected == null && nodes.isNotEmpty) _selected = nodes.first;

      _nodes = nodes;
      _failures = 0;
      _error = null;

      if (_tab == 2 &&
          _selected != null &&
          now.difference(_lastSpectrumRequest).inMilliseconds >= 1000) {
        await _fetchSpectrum();
      }
    } catch (_) {
      _failures++;
      if (_failures >= 3) {
        _error = 'Brak połączenia z serwerem';
      }
    } finally {
      _loading = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _fetchSpectrum() async {
    if (_selected == null) return;
    _lastSpectrumRequest = DateTime.now();
    for (final axisName in const ['x', 'y', 'z']) {
      try {
        final response = await _get(
            '/api/nodes/${_selected!.id}/spectrum?axis=$axisName');
        if (response.statusCode != 200) continue;
        final body = jsonObject(utf8.decode(response.bodyBytes));
        final axes = body['axes'] as Map<String, dynamic>? ?? {};
        final axis = axes[axisName];
        if (axis is Map) {
          final spectrum =
              Spectrum.fromJson(Map<String, dynamic>.from(axis));
          _spectra[axisName] = spectrum;
        }
      } catch (_) {
        _spectra.remove(axisName);
      }
    }
  }

  Color _linkColor(String link) {
    switch (link) {
      case 'ONLINE':
        return const Color(0xFF168A73);
      case 'DEGRADED':
        return Colors.amber;
      case 'OFFLINE':
        return Colors.grey;
      case 'ERROR':
        return Colors.red;
      default:
        return Colors.blueGrey;
    }
  }

  String _linkLabel(String link) {
    switch (link) {
      case 'DISCOVERED':
        return 'Łączenie';
      case 'ONLINE':
        return 'Online';
      case 'DEGRADED':
        return 'Słabe';
      case 'OFFLINE':
        return 'Offline';
      case 'ERROR':
        return 'Błąd';
      default:
        return link;
    }
  }

  Widget _numberSetting(
    String label,
    double value,
    ValueChanged<double> onChanged,
  ) {
    return SizedBox(
      width: 155,
      child: TextField(
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        controller: TextEditingController(text: value.toString()),
        onChanged: (text) {
          final parsed = double.tryParse(text.replaceAll(',', '.'));
          if (parsed != null) onChanged(parsed);
        },
      ),
    );
  }

  Future<void> _exportCsv() async {
    final mac = _selected?.mac;
    if (mac == null) return;
    final history = _history[mac] ?? const <Map<String, dynamic>>[];
    final rows = <String>[
      'session;mac;name;timestamp;frameId;rmsG;magnitudeG;rmsXG;rmsYG;rmsZG;meanXG;meanYG;meanZG;peakXG;peakYG;peakZG;dominantXHz;dominantYHz;dominantZHz;validSamples;windowSize;qualityFlags;batteryPercent;temperatureC;lostSamples',
    ];
    final name = (_aliases[mac] ?? _selected?.name ?? 'modul').replaceAll(';', ',');
    for (final sample in history) {
      rows.add([
        DateTime.fromMillisecondsSinceEpoch(
          (sample['time'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
        ).toIso8601String(),
        mac,
        name,
        sample['time'] ?? '',
        sample['frameId'] ?? '',
        sample['rms'] ?? '',
        sample['magnitude'] ?? '',
        sample['rmsX'] ?? '',
        sample['rmsY'] ?? '',
        sample['rmsZ'] ?? '',
        sample['meanX'] ?? '',
        sample['meanY'] ?? '',
        sample['meanZ'] ?? '',
        sample['peakX'] ?? '',
        sample['peakY'] ?? '',
        sample['peakZ'] ?? '',
        sample['dominantX'] ?? '',
        sample['dominantY'] ?? '',
        sample['dominantZ'] ?? '',
        sample['validSamples'] ?? '',
        sample['windowSize'] ?? '',
        sample['qualityFlags'] ?? '',
        sample['batteryPercent'] ?? '',
        sample['temperatureC'] ?? '',
        sample['lostSamples'] ?? '',
      ].join(';'));
    }
    await _nativeChannel.invokeMethod<void>('exportCsv', rows.join('\n'));
  }

  Future<void> _exportPdf() async {
    final node = _selected;
    if (node == null) return;
    final metrics = node.metrics;
    final status = node.status;
    final pdf = pw.Document();
    final mac = node.mac;
    final name = _aliases[mac] ?? node.name;
    final history = _history[mac] ?? const <Map<String, dynamic>>[];
    final quality = metrics == null
        ? 'Brak pomiaru'
        : '${metrics.validSamples}/${metrics.windowSize} ważnych próbek '
            '(flagi quality ${metrics.qualityFlags})';
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Text(
              'Raport pomiarowy - $name',
              style: pw.TextStyle(
                fontSize: 20,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
          ),
          pw.Text('Obiekt: ${_objectName.isEmpty ? 'niepodany' : _objectName}'),
          pw.Text(
              'Lokalizacja: ${_measurementLocation.isEmpty ? 'niepodana' : _measurementLocation}'),
          pw.Text(
              'Warunki: ${_measurementConditions.isEmpty ? 'niepodane' : _measurementConditions}'),
          pw.Text('MAC: $mac'),
          pw.Text('Wygenerowano: ${DateTime.now().toIso8601String()}'),
          pw.SizedBox(height: 12),
          pw.Text('Stan i łącze',
              style: pw.TextStyle(
                  fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.Text('Link: ${node.link}, online: ${node.online}'),
          pw.Text('Stan urządzenia: ${node.deviceState}'),
          pw.Text('RSSI: ${node.rssi == 0 ? 'brak danych' : '${node.rssi} dBm'}'),
          pw.Text('Bateria: ${status?.batteryPercent ?? '—'}%'),
          pw.Text(
              'Temperatura: ${status?.temperatureC?.toStringAsFixed(1) ?? '—'} °C'),
          pw.Text('Jakość: $quality'),
          pw.SizedBox(height: 12),
          pw.Text('Pomiar całkowity',
              style: pw.TextStyle(
                  fontSize: 14, fontWeight: pw.FontWeight.bold)),
          if (metrics != null) ...[
            pw.Text(
                'RMS całkowite: ${(metrics.rmsTotal / 9.80665).toStringAsFixed(4)} g'),
            pw.Text(
                'Magnituda: ${(
                  math.sqrt(
                    math.pow(metrics.x.mean, 2) +
                        math.pow(metrics.y.mean, 2) +
                        math.pow(metrics.z.mean, 2) +
                        math.pow(metrics.x.rms, 2) +
                        math.pow(metrics.y.rms, 2) +
                        math.pow(metrics.z.rms, 2),
                  ) /
                  9.80665
                ).toStringAsFixed(4)} g'),
            pw.Text('Frame: ${metrics.frameId}'),
            pw.Text(
                'Częstotliwość próbkowania: ${metrics.sampleRateHz.toStringAsFixed(1)} Hz'),
          ],
          pw.SizedBox(height: 12),
          pw.Text('Osie',
              style: pw.TextStyle(
                  fontSize: 14, fontWeight: pw.FontWeight.bold)),
          for (final entry in {
            'X': metrics?.x,
            'Y': metrics?.y,
            'Z': metrics?.z,
          }.entries)
            if (entry.value != null)
              pw.Text(
                '${entry.key}: RMS ${(entry.value!.rms / 9.80665).toStringAsFixed(4)} g, '
                'peak ${(entry.value!.peak / 9.80665).toStringAsFixed(4)} g, '
                'crest ${entry.value!.crestFactor.toStringAsFixed(2)}, '
                'kurtoza ${entry.value!.kurtosis.toStringAsFixed(2)}, '
                'dominanta ${entry.value!.dominantFrequencyHz.toStringAsFixed(1)} Hz',
              ),
          pw.SizedBox(height: 12),
          pw.Text('Alarmy i flagi',
              style: pw.TextStyle(
                  fontSize: 14, fontWeight: pw.FontWeight.bold)),
          if (metrics != null)
            pw.Text(
                'Flagi jakości: ${metrics.qualityFlags}; '
                'X=${metrics.x.flags}, Y=${metrics.y.flags}, Z=${metrics.z.flags}'),
          pw.Text(
              'Flagi alarmów: ${status?.alarmFlags ?? 0}; '
              'utrata próbek: ${status?.lostSamples ?? '—'}'),
          pw.SizedBox(height: 12),
          pw.Text('Zapisane próbkowanie',
              style: pw.TextStyle(
                  fontSize: 14, fontWeight: pw.FontWeight.bold)),
          pw.Text('Liczba punktów historii: ${history.length}'),
          for (final event in _alarmEvents.take(20))
            pw.Text(event),
        ],
      ),
    );
    final bytes = await pdf.save();
    await _nativeChannel.invokeMethod<void>(
      'exportPdf',
      base64.encode(bytes),
    );
  }

  ({double min, double max, double mean, double stdDev, int alarms}) 
      _trendStats(List<FlSpot> points) {
    if (points.isEmpty) {
      return (min: 0.0, max: 0.0, mean: 0.0, stdDev: 0.0, alarms: 0);
    }
    final values = points.map((point) => point.y).toList();
    final mean = values.reduce((a, b) => a + b) / values.length;
    final variance = values.fold<double>(
      0,
      (sum, value) => sum + math.pow(value - mean, 2).toDouble(),
    ) / values.length;
    var alarms = 0;
    for (final value in values) {
      if (value >= _rmsLimitG) alarms++;
    }
    return (
      min: values.reduce((a, b) => a < b ? a : b),
      max: values.reduce((a, b) => a > b ? a : b),
      mean: mean,
      stdDev: math.sqrt(variance),
      alarms: alarms,
    );
  }

  void _checkThresholds(SensorNode node, Metrics metrics) {
    final name = _aliases[node.mac] ?? node.name;
    final rmsG = metrics.rmsTotal / 9.80665;
    final peakG = math.max(
      math.max(metrics.x.peak, metrics.y.peak),
      metrics.z.peak,
    ) / 9.80665;
    final dominantHz = [
      metrics.x.dominantFrequencyHz,
      metrics.y.dominantFrequencyHz,
      metrics.z.dominantFrequencyHz,
    ].reduce((a, b) => a > b ? a : b);
    final warnings = <String>[];
    if (rmsG >= _rmsLimitG) {
      warnings.add('RMS ${rmsG.toStringAsFixed(3)} g >= próg $_rmsLimitG g');
    }
    if (peakG >= _peakLimitG) {
      warnings.add('Peak ${peakG.toStringAsFixed(3)} g >= próg $_peakLimitG g');
    }
    if (dominantHz >= _dominantLimitHz) {
      warnings.add('Dominanta ${dominantHz.toStringAsFixed(1)} Hz');
    }
    final temperature = node.status?.temperatureC;
    if (temperature != null && temperature >= _temperatureLimitC) {
      warnings.add('Temperatura ${temperature.toStringAsFixed(1)} °C');
    }
    final battery = node.status?.batteryPercent;
    if (battery != null && battery <= _batteryLimitPercent) {
      warnings.add('Bateria $battery%');
    }
    for (final warning in warnings) {
      final event = '${DateTime.now().toIso8601String()} | $name | $warning';
      if (_alarmEvents.isEmpty || _alarmEvents.last != event) {
        _alarmEvents.insert(0, event);
        if (_alarmEvents.length > 200) _alarmEvents.removeLast();
      }
    }
    if (_history[node.mac] != null &&
        _history[node.mac]!.length >= 2 &&
        warnings.isNotEmpty &&
        mounted) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('$name: ${warnings.join(" • ")}'),
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  List<(String, Color)> _qualityWarnings(int flags) {
    final warnings = <(String, Color)>[];
    if ((flags & 1) != 0) {
      warnings.add(('Luka w danych', Colors.orange));
    }
    if ((flags & 2) != 0) {
      warnings.add(('Przesterowanie czujnika', Colors.red));
    }
    if ((flags & 4) != 0) {
      warnings.add(('Częstotliwość nadal nominalna', Colors.blue));
    }
    if ((flags & 8) != 0) {
      warnings.add(('Przepełnienie bufora czujnika', Colors.red));
    }
    return warnings;
  }

  List<(String, Color)> _axisWarnings(int flags) {
    final warnings = <(String, Color)>[];
    if ((flags & 1) != 0) {
      warnings.add(('Sygnał płaski', Colors.orange));
    }
    if ((flags & 2) != 0) {
      warnings.add(('Błędne obliczenia', Colors.red));
    }
    if ((flags & 4) != 0) {
      warnings.add(('Oś nasycona', Colors.red));
    }
    if ((flags & 8) != 0) {
      warnings.add(('Dominanta powyżej 1000 Hz', Colors.orange));
    }
    return warnings;
  }

  List<(String, Color)> _alarmWarnings(int flags) {
    const alarms = <(int, String, Color)>[
      (1, 'Bateria: ostrzeżenie', Colors.orange),
      (2, 'Bateria: alarm', Colors.red),
      (4, 'Bateria: krytyczna', Colors.red),
      (8, 'Błąd czujnika', Colors.red),
      (16, 'Przepełnienie bufora czujnika', Colors.red),
      (32, 'Błąd komunikacji z czujnikiem', Colors.red),
      (64, 'Utrata próbek', Colors.orange),
      (128, 'Przesterowanie', Colors.red),
      (256, 'Stan baterii nieznany', Colors.orange),
      (512, 'Temperatura nieznana', Colors.orange),
      (1024, 'Mało pamięci w module', Colors.red),
      (2048, 'Błędy transmisji radiowej', Colors.orange),
      (4096, 'Moduł nie nadąża z obliczeniami', Colors.red),
      (8192, 'Konfiguracja fabryczna', Colors.blueGrey),
    ];
    return alarms
        .where((alarm) => (flags & alarm.$1) != 0)
        .map((alarm) => (alarm.$2, alarm.$3))
        .toList();
  }

  Future<void> _editAlias(SensorNode node) async {
    final controller = TextEditingController(
      text: _aliases[node.mac] ?? node.name,
    );
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nazwa modułu'),
        content: TextField(
          controller: controller,
          maxLength: 16,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'np. oś przednia'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Anuluj'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Zapisz'),
          ),
        ],
      ),
    );
    if (value != null) {
      if (value.isEmpty) {
        _aliases.remove(node.mac);
      } else {
        _aliases[node.mac] = value;
      }
      await _saveAliases();
      setState(() {});
    }
  }

  Widget _statusChip(SensorNode node) {
    final color = _linkColor(node.link);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 9, color: color),
          const SizedBox(width: 6),
          Text(_linkLabel(node.link),
              style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Widget _overview() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.wifi_off, size: 56, color: Colors.grey),
              const SizedBox(height: 12),
              Text(_error!, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const Text(
                'Połącz telefon z Wi-Fi „accel-server” i wpisz hasło 12345678.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _poll,
                icon: const Icon(Icons.refresh),
                label: const Text('Ponów'),
              ),
            ],
          ),
        ),
      );
    }
    if (_nodes.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('Oczekiwanie na moduły pomiarowe'),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _nodes.length,
      itemBuilder: (context, index) {
        final node = _nodes[index];
        final metrics = node.metrics;
        final isSelected = _selected?.mac == node.mac;
        final title = _aliases[node.mac] ?? node.name;
        final g = metrics == null ? null : metrics.rmsTotal / 9.80665;
        final magnitudeG = metrics == null
            ? null
            : math.sqrt(
                  math.pow(metrics.x.mean, 2) +
                      math.pow(metrics.y.mean, 2) +
                      math.pow(metrics.z.mean, 2) +
                      math.pow(metrics.x.rms, 2) +
                      math.pow(metrics.y.rms, 2) +
                      math.pow(metrics.z.rms, 2),
                ) /
                9.80665;
        final stale = metrics == null || metrics.stale || !node.online;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: isSelected
              ? Theme.of(context).colorScheme.primaryContainer
              : null,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() {
              _selected = node;
              _tab = 1;
            }),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(node.mac,
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 10),
                        _statusChip(node),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        g == null ? '—' : g.toStringAsFixed(3),
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                              color: stale
                                  ? Theme.of(context).disabledColor
                                  : null,
                            ),
                      ),
                      Text(stale ? 'g RMS (nieaktualne)' : 'g RMS',
                          style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 4),
                      Text(
                        magnitudeG == null
                            ? 'Magnituda: —'
                            : 'Magnituda: ${magnitudeG.toStringAsFixed(3)} g',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: stale
                                  ? Theme.of(context).disabledColor
                                  : null,
                            ),
                      ),
                    ],
                  ),
                  IconButton(
                    tooltip: 'Zmień nazwę',
                    onPressed: () => _editAlias(node),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _trendChart() {
    if (_selected == null) {
      return const Center(child: Text('Wybierz moduł'));
    }
    final allPoints = _trends[_selected!.mac] ?? [];
    final allMagnitudePoints =
        _magnitudeTrends[_selected!.mac] ?? [];
    final latestTime = [
      ...allPoints,
      ...allMagnitudePoints,
    ].fold<double>(
      0,
      (latest, point) => point.x > latest ? point.x : latest,
    );
    final cutoff =
        latestTime - Duration(minutes: _trendWindowMinutes).inMilliseconds;
    final points =
        allPoints.where((point) => point.x >= cutoff).toList();
    final magnitudePoints =
        allMagnitudePoints.where((point) => point.x >= cutoff).toList();
    if (points.isEmpty && magnitudePoints.isEmpty) {
      return const Center(child: Text('Oczekiwanie na zmiany pomiaru'));
    }
    final values = [
      ...points.map((point) => point.y),
      ...magnitudePoints.map((point) => point.y),
    ];
    final maxY = values.reduce((a, b) => a > b ? a : b);
    final minY = values.reduce((a, b) => a < b ? a : b);
    final chartMinY = (minY - 0.05).clamp(0.0, double.infinity).toDouble();
    final chartMaxY = maxY + 0.05;
    final timePoints = [...points, ...magnitudePoints];
    final minX = timePoints
        .map((point) => point.x)
        .reduce((a, b) => a < b ? a : b);
    var maxX = timePoints
        .map((point) => point.x)
        .reduce((a, b) => a > b ? a : b);
    if (maxX <= minX) {
      maxX = minX + 1000;
    }
    final xSpan = maxX - minX;
    final xInterval = xSpan <= 5000
        ? 1000.0
        : (xSpan / 4).ceilToDouble();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButton<SensorNode>(
                isExpanded: true,
                value: _selected,
                items: _nodes
                    .map((node) => DropdownMenuItem(
                          value: node,
                          child: Text(_aliases[node.mac] ?? node.name),
                        ))
                    .toList(),
                onChanged: (node) => setState(() => _selected = node),
              ),
              Row(
                children: [
                  Expanded(
                    child: DropdownButton<int>(
                      isExpanded: true,
                      value: _trendWindowMinutes,
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1 minuta')),
                        DropdownMenuItem(value: 5, child: Text('5 minut')),
                        DropdownMenuItem(value: 30, child: Text('30 minut')),
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setState(() => _trendWindowMinutes = value);
                          _saveSettings();
                        }
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Eksportuj CSV',
                    onPressed: _exportCsv,
                    icon: const Icon(Icons.download),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 12,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 3,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      const Text('RMS drgań'),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 3,
                        color: Colors.orange,
                      ),
                      const SizedBox(width: 6),
                      const Text('Magnituda całkowita'),
                    ],
                  ),
                ],
              ),
              Builder(
                builder: (context) {
                  final stats = _trendStats(points);
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Okno: min ${stats.min.toStringAsFixed(3)} g • '
                      'max ${stats.max.toStringAsFixed(3)} g • '
                      'średnia ${stats.mean.toStringAsFixed(3)} g • '
                      'σ ${stats.stdDev.toStringAsFixed(3)} g • '
                      'próg RMS: ${stats.alarms}',
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LineChart(
              LineChartData(
                minX: minX,
                maxX: maxX,
                minY: chartMinY,
                maxY: chartMaxY,
                gridData: const FlGridData(show: true),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  rightTitles: const AxisTitles(
                    sideTitles: SideTitles(showTitles: false),
                  ),
                  leftTitles: AxisTitles(
                    axisNameWidget: const Text(
                      'g',
                      style: TextStyle(fontSize: 11),
                    ),
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 42,
                      maxIncluded: false,
                      getTitlesWidget: (value, meta) => Text(
                        value.toStringAsFixed(
                          chartMaxY - chartMinY < 1 ? 2 : 1,
                        ),
                        style: const TextStyle(fontSize: 10),
                      ),
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    axisNameWidget: const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text(
                        'Starsze  →  Teraz',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 38,
                      interval: xInterval,
                      getTitlesWidget: (value, meta) {
                        final secondsAgo =
                            ((maxX - value) / 1000).clamp(0, double.infinity);
                        final label = secondsAgo < 0.05
                            ? 'Teraz'
                            : '-${secondsAgo >= 10 ? secondsAgo.round() : secondsAgo.toStringAsFixed(1)} s';
                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            label,
                            style: const TextStyle(fontSize: 10),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                lineBarsData: [
                  LineChartBarData(
                    spots: points,
                    isCurved: true,
                    preventCurveOverShooting: true,
                    barWidth: 3,
                    dotData: const FlDotData(show: false),
                    belowBarData: BarAreaData(
                      show: true,
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.12),
                    ),
                  ),
                  LineChartBarData(
                    spots: magnitudePoints,
                    isCurved: true,
                    preventCurveOverShooting: true,
                    barWidth: 3,
                    dotData: const FlDotData(show: false),
                    color: Colors.orange,
                  ),
                ],
              ),
              duration: Duration.zero,
            ),
          ),
        ),
      ],
    );
  }

  Widget _spectrumChart() {
    if (_selected == null) {
      return const Center(child: Text('Wybierz moduł'));
    }
    if (_spectra.isEmpty) {
      return Column(
        children: [
          _spectrumControls(),
          const Expanded(
            child: Center(child: Text('Oczekiwanie na komplet widma')),
          ),
        ],
      );
    }
    final spotsByAxis = <String, List<FlSpot>>{};
    for (final entry in _spectra.entries) {
      final spots = <FlSpot>[];
      for (var i = 0; i < entry.value.amplitude.length; i++) {
        final hz =
            entry.value.startHz + i * entry.value.stepHz;
        if (hz >= 5 && hz <= 1500) {
          spots.add(FlSpot(hz, entry.value.amplitude[i] / 9.80665));
        }
      }
      spotsByAxis[entry.key] = spots;
    }
    if (spotsByAxis.values.every((spots) => spots.isEmpty)) {
      return const Center(child: Text('Brak danych widma'));
    }
    final selectedSpots =
        spotsByAxis[_selectedAxis] ?? const <FlSpot>[];
    FlSpot? peak;
    if (selectedSpots.isNotEmpty) {
      peak = selectedSpots.reduce(
        (a, b) => a.y >= b.y ? a : b,
      );
    }
    const colors = <String, Color>{
      'x': Color(0xFF168A73),
      'y': Colors.orange,
      'z': Colors.purple,
    };
    final lineBars = spotsByAxis.entries
        .where((entry) => entry.value.isNotEmpty)
        .map(
          (entry) => LineChartBarData(
            spots: entry.value,
            isCurved: true,
            barWidth: entry.key == _selectedAxis ? 3 : 1.5,
            dotData: const FlDotData(show: false),
            color: colors[entry.key],
            belowBarData: entry.key == _selectedAxis
                ? BarAreaData(
                    show: true,
                    color: colors[entry.key]!.withValues(alpha: 0.10),
                  )
                : BarAreaData(show: false),
          ),
        )
        .toList();
    return Column(
      children: [
        _spectrumControls(),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  peak == null
                      ? 'Brak piku dla osi ${_selectedAxis.toUpperCase()}'
                      : 'Pik ${_selectedAxis.toUpperCase()}: ${peak.x.toStringAsFixed(1)} Hz • ${peak.y.toStringAsFixed(4)} g',
                ),
                const SizedBox(height: 4),
                const Text(
                  'Zakres 1000–1500 Hz oznaczony jako mniej wiarygodny',
                  style: TextStyle(fontSize: 12, color: Colors.orange),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  children: const [
                    Text('● X', style: TextStyle(color: Color(0xFF168A73))),
                    Text('● Y', style: TextStyle(color: Colors.orange)),
                    Text('● Z', style: TextStyle(color: Colors.purple)),
                  ],
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LineChart(
              LineChartData(
                minX: 5,
                maxX: 1500,
                gridData: const FlGridData(show: true),
                borderData: FlBorderData(show: false),
                titlesData: const FlTitlesData(
                  topTitles:
                      AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles:
                      AxisTitles(sideTitles: SideTitles(showTitles: false)),
                ),
                lineBarsData: lineBars,
              ),
              duration: Duration.zero,
            ),
          ),
        ),
      ],
    );
  }

  Widget _spectrumControls() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: DropdownButton<SensorNode>(
              isExpanded: true,
              value: _selected,
              items: _nodes
                  .map((node) => DropdownMenuItem(
                        value: node,
                        child: Text(_aliases[node.mac] ?? node.name),
                      ))
                  .toList(),
              onChanged: (node) {
                setState(() {
                  _selected = node;
                  _spectra.clear();
                });
                _fetchSpectrum();
              },
            ),
          ),
          const SizedBox(width: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'x', label: Text('X')),
              ButtonSegment(value: 'y', label: Text('Y')),
              ButtonSegment(value: 'z', label: Text('Z')),
            ],
            selected: {_selectedAxis},
            onSelectionChanged: (value) {
              setState(() {
                _selectedAxis = value.first;
              });
              _fetchSpectrum();
            },
          ),
        ],
      ),
    );
  }

  Widget _details() {
    final node = _selected;
    if (node == null) return const Center(child: Text('Wybierz moduł'));
    final metrics = node.metrics;
    final status = node.status;
    final battery = status?.batteryPercent;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _aliases[node.mac] ?? node.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    _statusChip(node),
                  ],
                ),
                const SizedBox(height: 10),
                Text('MAC: ${node.mac}'),
                Text('Stany: ${node.deviceState}'),
                Text('RSSI: ${node.rssi == 0 ? 'brak danych' : '${node.rssi} dBm'}'),
                Text('Ostatni sygnał: ${node.lastSeenMs} ms temu'),
                if (battery != null) Text('Bateria: $battery%'),
                if (status?.temperatureC != null)
                  Text('Temperatura: ${status!.temperatureC!.toStringAsFixed(1)} °C'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Sesja pomiarowa i ustawienia',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Nazwa obiektu',
                    border: OutlineInputBorder(),
                  ),
                  controller: TextEditingController(text: _objectName),
                  onChanged: (value) => _objectName = value,
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Lokalizacja modułu',
                    border: OutlineInputBorder(),
                  ),
                  controller: TextEditingController(text: _measurementLocation),
                  onChanged: (value) => _measurementLocation = value,
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Warunki pomiaru',
                    border: OutlineInputBorder(),
                  ),
                  controller:
                      TextEditingController(text: _measurementConditions),
                  onChanged: (value) => _measurementConditions = value,
                ),
                const SizedBox(height: 10),
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Adres serwera',
                    border: OutlineInputBorder(),
                  ),
                  keyboardType: TextInputType.url,
                  controller: TextEditingController(text: _baseUrl),
                  onChanged: (value) => _baseUrl = value.trim(),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    _numberSetting('RMS g', _rmsLimitG,
                        (value) => _rmsLimitG = value),
                    _numberSetting('Peak g', _peakLimitG,
                        (value) => _peakLimitG = value),
                    _numberSetting('Temperatura °C', _temperatureLimitC,
                        (value) => _temperatureLimitC = value),
                    _numberSetting('Bateria %', _batteryLimitPercent,
                        (value) => _batteryLimitPercent = value),
                    _numberSetting('Dominanta Hz', _dominantLimitHz,
                        (value) => _dominantLimitHz = value),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButton<int>(
                        isExpanded: true,
                        value: _trendWindowMinutes,
                        items: const [
                          DropdownMenuItem(value: 1, child: Text('Trend 1 min')),
                          DropdownMenuItem(value: 5, child: Text('Trend 5 min')),
                          DropdownMenuItem(value: 30, child: Text('Trend 30 min')),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _trendWindowMinutes = value);
                            _saveSettings();
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        await _saveSettings();
                        if (mounted) setState(() {});
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Ustawienia zapisane'),
                            ),
                          );
                        }
                      },
                      child: const Text('Zapisz'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _exportCsv,
                  icon: const Icon(Icons.download),
                  label: const Text('Eksportuj historię CSV'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _exportPdf,
                  icon: const Icon(Icons.picture_as_pdf),
                  label: const Text('Eksportuj raport PDF'),
                ),
              ],
            ),
          ),
        ),
        if (metrics != null) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Podstawowe parametry pomiaru',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Text(
                    'Magnituda całkowita: ${(
                      math.sqrt(
                        math.pow(metrics.x.mean, 2) +
                            math.pow(metrics.y.mean, 2) +
                            math.pow(metrics.z.mean, 2) +
                            math.pow(metrics.x.rms, 2) +
                            math.pow(metrics.y.rms, 2) +
                            math.pow(metrics.z.rms, 2),
                      ) /
                      9.80665
                    ).toStringAsFixed(4)} g',
                  ),
                  Text('Frame: ${metrics.frameId}'),
                  Text('Rate: ${metrics.sampleRateHz.toStringAsFixed(1)} Hz'),
                  Text('Ważne próbki: ${metrics.validSamples}/${metrics.windowSize}'),
                  Text('Wiek danych: ${metrics.ageMs} ms'),
                  Text('Timestamp okna: ${metrics.nodeTimestampUs} µs'),
                  Text('Rozmiar okna: ${metrics.windowSize} próbek'),
                  Text('Flagi quality: ${metrics.qualityFlags}'),
                ],
              ),
            ),
          ),
          ...['x', 'y', 'z'].map((axisName) {
            final axis = switch (axisName) {
              'x' => metrics.x,
              'y' => metrics.y,
              _ => metrics.z,
            };
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Oś ${axisName.toUpperCase()}',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 10),
                      Text('Średnia: ${(axis.mean / 9.80665).toStringAsFixed(4)} g'),
                      Text('RMS: ${(axis.rms / 9.80665).toStringAsFixed(4)} g'),
                      Text('Peak: ${(axis.peak / 9.80665).toStringAsFixed(4)} g'),
                      Text('Peak-to-peak: ${(axis.peakToPeak / 9.80665).toStringAsFixed(4)} g'),
                      Text('Crest factor: ${axis.crestFactor.toStringAsFixed(3)}'),
                      Text('Kurtoza: ${axis.kurtosis.toStringAsFixed(3)}'),
                      Text('Skośność: ${axis.skewness.toStringAsFixed(3)}'),
                      Text('Dominant frequency: ${axis.dominantFrequencyHz.toStringAsFixed(2)} Hz'),
                      Text('Dominant amplitude: ${(axis.dominantAmplitude / 9.80665).toStringAsFixed(4)} g'),
                      Text('Flagi osi: ${axis.flags}'),
                      const Text(
                        'Bit 1 płaski • bit 2 błędne obliczenia • '
                        'bit 4 nasycenie • bit 8 dominanta >1000 Hz',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      const SizedBox(height: 8),
                      ..._axisWarnings(axis.flags).isEmpty
                          ? [
                              const Row(
                                children: [
                                  Icon(Icons.check_circle,
                                      size: 18, color: Color(0xFF168A73)),
                                  SizedBox(width: 8),
                                  Expanded(child: Text('Nie wykryto flag osi')),
                                ],
                              ),
                            ]
                          : _axisWarnings(axis.flags).map(
                              (warning) => Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Row(
                                  children: [
                                    Icon(Icons.warning_amber_rounded,
                                        size: 18, color: warning.$2),
                                    const SizedBox(width: 8),
                                    Expanded(child: Text(warning.$1)),
                                  ],
                                ),
                              ),
                            ),
                      const SizedBox(height: 8),
                      const Text('RMS w pasmach',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      ...[
                        ('10–100 Hz', 0),
                        ('100–500 Hz', 1),
                        ('500–1000 Hz', 2),
                        ('1000–2000 Hz', 3),
                      ].map((band) {
                        final ms2 =
                            band.$2 < axis.bandRms.length
                                ? axis.bandRms[band.$2]
                                : 0.0;
                        return Text(
                          '${band.$1}: ${(ms2 / 9.80665).toStringAsFixed(4)} g'
                          '${band.$2 == 3 ? ' (orientacyjnie)' : ''}',
                        );
                      }),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Jakość pomiaru',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Text(
                    metrics.validSamples == metrics.windowSize
                        ? 'Kompletne okno pomiarowe'
                        : 'Niekompletne okno pomiarowe',
                  ),
                  Text(
                    'Ważne próbki: ${metrics.validSamples}/${metrics.windowSize}',
                  ),
                  const SizedBox(height: 8),
                  ..._qualityWarnings(metrics.qualityFlags).isEmpty
                      ? [
                          const Row(
                            children: [
                              Icon(Icons.check_circle,
                                  size: 18, color: Color(0xFF168A73)),
                              SizedBox(width: 8),
                              Expanded(child: Text('Nie wykryto flag jakości')),
                            ],
                          ),
                        ]
                      : _qualityWarnings(metrics.qualityFlags).map(
                          (warning) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.warning_amber_rounded,
                                    size: 18, color: warning.$2),
                                const SizedBox(width: 8),
                                Expanded(child: Text(warning.$1)),
                              ],
                            ),
                          ),
                        ),
                  const SizedBox(height: 8),
                  const Text('Wszystkie flagi jakości',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  ...[
                    (1, 'Luka w danych'),
                    (2, 'Przesterowanie'),
                    (4, 'Nominalny sampleRateHz'),
                    (8, 'Przepełnienie bufora'),
                  ].map(
                    (flag) => Text(
                      '${flag.$2}: '
                      '${(metrics.qualityFlags & flag.$1) != 0 ? 'AKTYWNA' : 'nieaktywna'}',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (status != null) ...[
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Diagnostyka',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Text('Uptime modułu: ${status.uptimeS ?? '—'} s'),
                  Text('Utracone próbki: ${status.lostSamples ?? '—'}'),
                  Text('Bateria: ${status.batteryMv == null ? '—' : '${status.batteryMv} mV'}'),
                  Text('Temperatura: ${status.temperatureC == null ? '—' : '${status.temperatureC!.toStringAsFixed(1)} °C'}'),
                  Text('Flagi alarmów: ${status.alarmFlags ?? 0}'),
                  const SizedBox(height: 8),
                  ..._alarmWarnings(status.alarmFlags ?? 0).isEmpty
                      ? [
                          const Row(
                            children: [
                              Icon(Icons.check_circle,
                                  size: 18, color: Color(0xFF168A73)),
                              SizedBox(width: 8),
                              Expanded(child: Text('Brak aktywnych alarmów')),
                            ],
                          ),
                        ]
                      : _alarmWarnings(status.alarmFlags ?? 0).map(
                          (warning) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.error_outline,
                                    size: 18, color: warning.$2),
                                const SizedBox(width: 8),
                                Expanded(child: Text(warning.$1)),
                              ],
                            ),
                          ),
                        ),
                  const SizedBox(height: 8),
                  const Text('Wszystkie flagi alarmów',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  ...[
                    (1, 'Bateria ostrzeżenie'),
                    (2, 'Bateria alarm'),
                    (4, 'Bateria krytyczna'),
                    (8, 'Błąd czujnika'),
                    (16, 'Przepełnienie bufora'),
                    (32, 'Błąd komunikacji'),
                    (64, 'Utrata próbek'),
                    (128, 'Przesterowanie'),
                    (256, 'Bateria nieznana'),
                    (512, 'Temperatura nieznana'),
                    (1024, 'Mało pamięci'),
                    (2048, 'Błędy transmisji'),
                    (4096, 'Moduł nie nadąża'),
                    (8192, 'Konfiguracja fabryczna'),
                  ].map(
                    (flag) => Text(
                      'Bit ${flag.$1} ${flag.$2}: '
                      '${((status.alarmFlags ?? 0) & flag.$1) != 0 ? 'AKTYWNY' : 'nieaktywny'}',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Ostatni błąd',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                if (node.lastError == null)
                  const Row(
                    children: [
                      Icon(Icons.check_circle,
                          size: 18, color: Color(0xFF168A73)),
                      SizedBox(width: 8),
                      Expanded(child: Text('Brak ostatniego błędu')),
                    ],
                  )
                else ...[
                  Text('Kod: ${node.lastError!['code'] ?? '—'}'),
                  Text('Opis: ${node.lastError!['text'] ?? '—'}'),
                  const SizedBox(height: 6),
                  const Text(
                    'Ostatni błąd może pozostać zapamiętany po problemie.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Liczniki diagnostyczne',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                if (node.counters.isEmpty)
                  const Text('Serwer nie przesłał liczników')
                else
                  ...[
                    ('rxPackets', 'Pakiety odebrane'),
                    ('lostPackets', 'Pakiety utracone'),
                    ('duplicates', 'Duplikaty'),
                    ('protocolErrors', 'Błędy protokołu'),
                    ('restarts', 'Restarty'),
                    ('metricsFrames', 'Ramki pomiarowe'),
                    ('spectra', 'Widma'),
                  ].map(
                    (counter) => Text(
                      '${counter.$2}: ${node.counters[counter.$1] ?? 0}',
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Zdarzenia i przekroczenia',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 10),
                if (_alarmEvents.isEmpty)
                  const Text('Brak przekroczeń progów')
                else
                  ..._alarmEvents.take(30).map(
                        (event) => Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(event),
                        ),
                      ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _status == null
        ? 'Czujnik drgań'
        : 'Czujnik drgań • v${_status!.version}';
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Icon(
              _error == null ? Icons.wifi : Icons.wifi_off,
              color: _error == null ? const Color(0xFF168A73) : Colors.grey,
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [_overview(), _trendChart(), _spectrumChart(), _details()],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) async {
          setState(() => _tab = index);
          if (index == 2) await _fetchSpectrum();
        },
        destinations: const [
          NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard),
              label: 'Moduły'),
          NavigationDestination(
              icon: Icon(Icons.show_chart),
              selectedIcon: Icon(Icons.show_chart),
              label: 'Trend'),
          NavigationDestination(
              icon: Icon(Icons.graphic_eq),
              selectedIcon: Icon(Icons.graphic_eq),
              label: 'Widmo'),
          NavigationDestination(
              icon: Icon(Icons.info_outline),
              selectedIcon: Icon(Icons.info),
              label: 'Szczegóły'),
        ],
      ),
    );
  }
}
