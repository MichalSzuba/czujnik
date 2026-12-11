import 'dart:convert';

double _d(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

int _i(dynamic value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

class ServerStatus {
  final String firmware;
  final String version;
  final int uptimeS;
  final int channel;
  final int maxNodes;
  final int knownNodes;
  final int onlineNodes;

  ServerStatus({
    required this.firmware,
    required this.version,
    required this.uptimeS,
    required this.channel,
    required this.maxNodes,
    required this.knownNodes,
    required this.onlineNodes,
  });

  factory ServerStatus.fromJson(Map<String, dynamic> json) => ServerStatus(
        firmware: json['firmware']?.toString() ?? '',
        version: json['version']?.toString() ?? '',
        uptimeS: _i(json['uptimeS']),
        channel: _i(json['channel']),
        maxNodes: _i(json['maxNodes']),
        knownNodes: _i(json['knownNodes']),
        onlineNodes: _i(json['onlineNodes']),
      );
}

class AxisMetrics {
  final double mean, rms, peak, peakToPeak, crestFactor, kurtosis, skewness;
  final double dominantFrequencyHz, dominantAmplitude;
  final List<double> bandRms;
  final int flags;

  AxisMetrics({
    required this.mean,
    required this.rms,
    required this.peak,
    required this.peakToPeak,
    required this.crestFactor,
    required this.kurtosis,
    required this.skewness,
    required this.dominantFrequencyHz,
    required this.dominantAmplitude,
    required this.bandRms,
    required this.flags,
  });

  factory AxisMetrics.fromJson(Map<String, dynamic> json) => AxisMetrics(
        mean: _d(json['mean']),
        rms: _d(json['rms']),
        peak: _d(json['peak']),
        peakToPeak: _d(json['peakToPeak']),
        crestFactor: _d(json['crestFactor']),
        kurtosis: _d(json['kurtosis']),
        skewness: _d(json['skewness']),
        dominantFrequencyHz: _d(json['dominantFrequencyHz']),
        dominantAmplitude: _d(json['dominantAmplitude']),
        bandRms: (json['bandRms'] as List? ?? const [])
            .map((value) => _d(value))
            .toList(),
        flags: _i(json['flags']),
      );
}

class Metrics {
  final int ageMs;
  final bool stale;
  final int frameId;
  final int nodeTimestampUs;
  final double sampleRateHz;
  final int windowSize, validSamples, qualityFlags;
  final double rmsTotal;
  final AxisMetrics x, y, z;

  Metrics({
    required this.ageMs,
    required this.stale,
    required this.frameId,
    required this.nodeTimestampUs,
    required this.sampleRateHz,
    required this.windowSize,
    required this.validSamples,
    required this.qualityFlags,
    required this.rmsTotal,
    required this.x,
    required this.y,
    required this.z,
  });

  factory Metrics.fromJson(Map<String, dynamic> json) => Metrics(
        ageMs: _i(json['ageMs']),
        stale: json['stale'] == true,
        frameId: _i(json['frameId']),
        nodeTimestampUs: _i(json['nodeTimestampUs']),
        sampleRateHz: _d(json['sampleRateHz']),
        windowSize: _i(json['windowSize']),
        validSamples: _i(json['validSamples']),
        qualityFlags: _i(json['qualityFlags']),
        rmsTotal: _d(json['rmsTotal']),
        x: AxisMetrics.fromJson(json['x'] as Map<String, dynamic>? ?? {}),
        y: AxisMetrics.fromJson(json['y'] as Map<String, dynamic>? ?? {}),
        z: AxisMetrics.fromJson(json['z'] as Map<String, dynamic>? ?? {}),
      );
}

class NodeStatus {
  final int ageMs;
  final int? batteryMv, batteryPercent, uptimeS, alarmFlags, lostSamples;
  final double? temperatureC;

  NodeStatus({
    required this.ageMs,
    required this.batteryMv,
    required this.batteryPercent,
    required this.temperatureC,
    required this.uptimeS,
    required this.alarmFlags,
    required this.lostSamples,
  });

  factory NodeStatus.fromJson(Map<String, dynamic> json) => NodeStatus(
        ageMs: _i(json['ageMs']),
        batteryMv: json['batteryMv'] == null ? null : _i(json['batteryMv']),
        batteryPercent:
            json['batteryPercent'] == null ? null : _i(json['batteryPercent']),
        temperatureC:
            json['temperatureC'] == null ? null : _d(json['temperatureC']),
        uptimeS: json['uptimeS'] == null ? null : _i(json['uptimeS']),
        alarmFlags: json['alarmFlags'] == null ? null : _i(json['alarmFlags']),
        lostSamples:
            json['lostSamples'] == null ? null : _i(json['lostSamples']),
      );
}

class SensorNode {
  final int id, nodeId, rssi, odrHz, rangeG;
  final String mac, name, link, deviceState;
  final bool online;
  final int lastSeenMs;
  final Metrics? metrics;
  final NodeStatus? status;
  final Map<String, dynamic>? lastError;
  final Map<String, int> counters;

  SensorNode({
    required this.id,
    required this.mac,
    required this.name,
    required this.nodeId,
    required this.link,
    required this.online,
    required this.deviceState,
    required this.rssi,
    required this.lastSeenMs,
    required this.odrHz,
    required this.rangeG,
    required this.metrics,
    required this.status,
    required this.lastError,
    required this.counters,
  });

  factory SensorNode.fromJson(Map<String, dynamic> json) {
    final metricsJson = json['metrics'];
    final statusJson = json['status'];
    final errorJson = json['lastError'];
    final countersJson = json['counters'];
    final counters = countersJson is Map
        ? countersJson.map(
            (key, value) => MapEntry(
              key.toString(),
              value is num ? value.toInt() : int.tryParse('$value') ?? 0,
            ),
          )
        : <String, int>{};
    return SensorNode(
      id: _i(json['id']),
      mac: json['mac']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Modul',
      nodeId: _i(json['nodeId']),
      link: json['link']?.toString() ?? 'UNKNOWN',
      online: json['online'] == true,
      deviceState: json['deviceState']?.toString() ?? 'IDLE',
      rssi: _i(json['rssi']),
      lastSeenMs: _i(json['lastSeenMs']),
      odrHz: _i(json['odrHz']),
      rangeG: _i(json['rangeG']),
      metrics: metricsJson is Map
          ? Metrics.fromJson(Map<String, dynamic>.from(metricsJson))
          : null,
      status: statusJson is Map
          ? NodeStatus.fromJson(Map<String, dynamic>.from(statusJson))
          : null,
      lastError: errorJson is Map
          ? Map<String, dynamic>.from(errorJson)
          : null,
      counters: counters,
    );
  }
}

class Spectrum {
  final int frameId, fftSize;
  final double sampleRateHz, startHz, stepHz;
  final List<double> amplitude;

  Spectrum({
    required this.frameId,
    required this.fftSize,
    required this.sampleRateHz,
    required this.startHz,
    required this.stepHz,
    required this.amplitude,
  });

  factory Spectrum.fromJson(Map<String, dynamic> json) => Spectrum(
        frameId: _i(json['frameId']),
        fftSize: _i(json['fftSize']),
        sampleRateHz: _d(json['sampleRateHz']),
        startHz: _d(json['startHz']),
        stepHz: _d(json['stepHz']),
        amplitude: (json['amplitude'] as List? ?? const [])
            .map((value) => _d(value))
            .toList(),
      );
}

Map<String, dynamic> jsonObject(String body) =>
    json.decode(body) as Map<String, dynamic>;
