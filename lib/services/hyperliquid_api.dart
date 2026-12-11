import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'package:wallet_monitor/models/fill.dart';

/// Max rows Hyperliquid returns per userFills / userFillsByTime response.
const int maxFillsPerRequest = 2000;

class FillPage {
  const FillPage(this.fills, this.rawCount, {this.minRawTime, this.maxRawTime});

  /// In-scope, well-formed fills, in API order.
  final List<Fill> fills;

  /// Rows the API returned before filtering (detects the [maxFillsPerRequest] cap).
  final int rawCount;
  bool get truncated => rawCount >= maxFillsPerRequest;

  /// Time range covered by all returned rows (including out-of-scope ones),
  /// used as pagination cursors.
  final int? minRawTime;
  final int? maxRawTime;
}

class ApiException implements Exception {
  ApiException(this.message, {this.rateLimited = false});
  final String message;
  final bool rateLimited;
  @override
  String toString() => message;
}

abstract class HyperliquidApi {
  /// Most recent fills (newest first), max 2000.
  Future<FillPage> userFills(String user);

  /// Fills with startTime ≤ time ≤ endTime, oldest first, max 2000.
  Future<FillPage> userFillsByTime(String user, int startTime, int endTime);

  /// Emits the time until which requests are held back by the client-side
  /// rate limiter (or a 429 cooldown), and null when that ends — so the UI can
  /// say "waiting" instead of "recovering".
  Stream<DateTime?> get throttleChanges;
}

/// Client-side weight limiter (Hyperliquid REST budget: 1200 weight/min/IP).
/// Fill queries cost 20 + 1 per 20 rows returned: the base cost is reserved
/// before sending and the row cost is [charge]d once the size is known, so a
/// small recovery window costs ~20 instead of a worst-case 120.
class RateLimiter {
  RateLimiter({this.perMinute = 1000, this.now = DateTime.now});
  final int perMinute;

  /// Current time; tests pass a fake clock.
  final DateTime Function() now;
  final List<(DateTime, int)> _spent = [];

  Duration reserve(int weight) {
    final currentTime = now();
    _spent.removeWhere(
      (e) => currentTime.difference(e.$1) >= const Duration(minutes: 1),
    );
    var used = _spent.fold<int>(0, (s, e) => s + e.$2);
    var wait = Duration.zero;
    var i = 0;
    while (used + weight > perMinute && i < _spent.length) {
      used -= _spent[i].$2;
      wait = _spent[i].$1
          .add(const Duration(minutes: 1))
          .difference(currentTime);
      i++;
    }
    _spent.add((currentTime.add(wait), weight));
    return wait;
  }

  /// Records cost that became known after the response.
  void charge(int weight) {
    if (weight > 0) _spent.add((now(), weight));
  }
}

/// Base weight of an info request for fills.
const int baseRequestWeight = 20;

class HttpHyperliquidApi implements HyperliquidApi {
  HttpHyperliquidApi({http.Client? client, RateLimiter? limiter}) {
    _client = client ?? http.Client();
    _limiter = limiter ?? RateLimiter();
  }

  static final Uri endpoint = Uri.parse('https://api.hyperliquid.xyz/info');
  late final http.Client _client;
  late final RateLimiter _limiter;
  DateTime? _cooldownUntil;
  final _throttle = StreamController<DateTime?>.broadcast();
  DateTime? _throttledUntil;
  int _waiting = 0;

  @override
  Stream<DateTime?> get throttleChanges => _throttle.stream;

  void _setThrottle(DateTime? v) {
    if (v == _throttledUntil) return;
    _throttledUntil = v;
    _throttle.add(v);
  }

  @override
  Future<FillPage> userFills(String user) =>
      _post({'type': 'userFills', 'user': user, 'aggregateByTime': false});

  @override
  Future<FillPage> userFillsByTime(String user, int startTime, int endTime) =>
      _post({
        'type': 'userFillsByTime',
        'user': user,
        'startTime': startTime,
        'endTime': endTime,
        'aggregateByTime': false,
      });

  Future<FillPage> _post(Map<String, Object> body) async {
    final cd = _cooldownUntil;
    if (cd != null && DateTime.now().isBefore(cd)) {
      throw ApiException('Rate limited — retrying later', rateLimited: true);
    }
    final wait = _limiter.reserve(baseRequestWeight);
    if (wait > Duration.zero) {
      _waiting++;
      final until = DateTime.now().add(wait);
      final cur = _throttledUntil;
      if (cur == null || until.isAfter(cur)) _setThrottle(until);
      await Future<void>.delayed(wait);
      if (--_waiting == 0) _setThrottle(null);
    }
    final http.Response res;
    try {
      res = await _client
          .post(
            endpoint,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
    } on TimeoutException {
      throw ApiException('Request timed out');
    } catch (e) {
      throw ApiException('Network error');
    }
    if (res.statusCode == 429) {
      _cooldownUntil = DateTime.now().add(const Duration(seconds: 30));
      _setThrottle(_cooldownUntil);
      Future<void>.delayed(const Duration(seconds: 30), () {
        if (_waiting == 0) _setThrottle(null);
      });
      throw ApiException('Rate limited by Hyperliquid', rateLimited: true);
    }
    if (res.statusCode != 200) {
      throw ApiException('HTTP ${res.statusCode}');
    }
    // Decode + parse off the UI thread on mobile (2000 rows ≈ 1 MB JSON).
    final page = await compute(decodeFillPage, res.body);
    _limiter.charge(page.rawCount ~/ 20);
    return page;
  }

  void close() => _client.close();
}

/// Top-level so it can run in a background isolate via [compute].
FillPage decodeFillPage(String body) {
  Object? json;
  try {
    json = jsonDecode(body);
  } catch (_) {
    throw ApiException('Malformed response');
  }
  if (json is! List) throw ApiException('Unexpected response shape');
  return pageFromJson(json);
}

FillPage pageFromJson(List<Object?> json) {
  int? lo, hi;
  for (final e in json) {
    if (e is Map) {
      final t = e['time'];
      if (t is int) {
        if (lo == null || t < lo) lo = t;
        if (hi == null || t > hi) hi = t;
      }
    }
  }
  return FillPage(
    parseFillList(json),
    json.length,
    minRawTime: lo,
    maxRawTime: hi,
  );
}
