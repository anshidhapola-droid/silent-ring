import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config.dart' as config;
import 'prefs.dart';

/// A non-2xx reply, or a network failure (`statusCode` null).
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => statusCode == null ? message : 'HTTP $statusCode: $message';
}

/// One item of `GET /rings` (design §4.4).
class Ring {
  const Ring({
    required this.ringId,
    required this.createdAt,
    required this.status,
    this.ackByName,
    this.ackAt,
  });

  factory Ring.fromJson(Map<String, dynamic> json) => Ring(
    ringId: json['ringId'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String),
    status: json['status'] as String? ?? 'ringing',
    ackByName: json['ackByName'] as String?,
    ackAt: json['ackAt'] == null ? null : DateTime.parse(json['ackAt'] as String),
  );

  final String ringId;
  final DateTime createdAt;

  /// `ringing` or `acked`.
  final String status;
  final String? ackByName;
  final DateTime? ackAt;

  bool get isAcked => status == 'acked';
}

class RingPage {
  const RingPage(this.items, this.nextCursor);

  final List<Ring> items;

  /// Opaque cursor for the next page, or null on the last page.
  final String? nextCursor;
}

/// Reply to `POST /rings/{ringId}/ack`.
class AckResult {
  const AckResult({required this.ackByName, required this.alreadyAcked});

  final String ackByName;

  /// True when another phone acknowledged first; [ackByName] is then that phone's name.
  final bool alreadyAcked;
}

/// Client for the app routes of the HTTP API (design §4.4). Every call sends `x-api-key`.
class Api {
  Api({String? baseUrl, String? appKey, http.Client? client, this.timeout = const Duration(seconds: 10)})
    : _base = (baseUrl ?? config.apiBaseUrl).replaceFirst(RegExp(r'/+$'), ''),
      _key = appKey ?? config.appKey,
      _client = client ?? http.Client();

  final String _base;
  final String _key;
  final http.Client _client;
  final Duration timeout;

  Map<String, String> get _headers => {'x-api-key': _key, 'content-type': 'application/json'};

  /// `POST /devices`: an upsert, so it's safe to call on every start (FR-40, FR-50).
  Future<void> registerDevice({
    required String deviceId,
    required String token,
    required String name,
    required AlertMode mode,
    required String appVersion,
  }) async {
    await _send('POST', '/devices', {
      'deviceId': deviceId,
      'token': token,
      'name': name,
      'mode': mode.name,
      'platform': 'android',
      'appVersion': appVersion,
    });
  }

  /// `DELETE /devices/{deviceId}`.
  Future<void> unregister(String deviceId) async {
    await _send('DELETE', '/devices/${Uri.encodeComponent(deviceId)}');
  }

  /// `GET /rings`, newest first (FR-48).
  Future<RingPage> getRings({int limit = 50, String? cursor}) async {
    final query = {'limit': '$limit', 'cursor': ?cursor};
    final json = await _send('GET', '/rings', null, query) as Map<String, dynamic>;
    final items = (json['items'] as List? ?? const [])
        .map((e) => Ring.fromJson(e as Map<String, dynamic>))
        .toList();
    return RingPage(items, json['nextCursor'] as String?);
  }

  /// `POST /rings/{ringId}/ack` (FR-46). Throws [ApiException] with 404 for an unknown ring.
  Future<AckResult> ack({required String ringId, required String deviceId, required String name}) async {
    final json =
        await _send('POST', '/rings/${Uri.encodeComponent(ringId)}/ack', {
              'deviceId': deviceId,
              'name': name,
            })
            as Map<String, dynamic>;
    return AckResult(
      ackByName: json['ackByName'] as String? ?? name,
      alreadyAcked: json['alreadyAcked'] as bool? ?? false,
    );
  }

  Future<Object?> _send(String method, String path, [Object? body, Map<String, String>? query]) async {
    final uri = Uri.parse('$_base$path').replace(queryParameters: query);
    final request = http.Request(method, uri)..headers.addAll(_headers);
    if (body != null) request.body = jsonEncode(body);

    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(timeout));
    } on Exception catch (e) {
      throw ApiException('Network error: $e');
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(_errorMessage(response), statusCode: response.statusCode);
    }
    if (response.body.isEmpty) return null;
    return jsonDecode(response.body);
  }

  static String _errorMessage(http.Response response) {
    try {
      final json = jsonDecode(response.body);
      if (json is Map && json['error'] != null) return '${json['error']}';
      if (json is Map && json['message'] != null) return '${json['message']}';
    } on FormatException {
      // Not JSON; fall through.
    }
    return response.reasonPhrase ?? 'Request failed';
  }
}

final api = Api();
