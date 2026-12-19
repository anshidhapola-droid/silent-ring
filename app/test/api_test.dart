import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:silent_ring/services/api.dart';
import 'package:silent_ring/services/prefs.dart';

const base = 'https://example.execute-api.ap-southeast-2.amazonaws.com';
const key = 'test-app-key';

/// An [Api] whose requests are recorded in [log] and answered by [handler].
Api apiWith(List<http.Request> log, Future<http.Response> Function(http.Request) handler) => Api(
  baseUrl: '$base/',
  appKey: key,
  client: MockClient((request) {
    log.add(request);
    return handler(request);
  }),
);

http.Response json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

void main() {
  late List<http.Request> log;
  setUp(() => log = []);

  test('registerDevice posts the design §4.4 body with the app key', () async {
    final api = apiWith(log, (_) async => json({'ok': true}));
    await api.registerDevice(
      deviceId: '8f1c0a4e-3a63-4a0e-9a57-1f4b2f0f3c11',
      token: 'fcm-token',
      name: 'Grandma',
      mode: AlertMode.alarm,
      appVersion: '1.0.0',
    );
    final r = log.single;
    expect(r.method, 'POST');
    expect(r.url.toString(), '$base/devices');
    expect(r.headers['x-api-key'], key);
    expect(jsonDecode(r.body), {
      'deviceId': '8f1c0a4e-3a63-4a0e-9a57-1f4b2f0f3c11',
      'token': 'fcm-token',
      'name': 'Grandma',
      'mode': 'alarm',
      'platform': 'android',
      'appVersion': '1.0.0',
    });
  });

  test('unregister sends DELETE and accepts 204 with no body', () async {
    final api = apiWith(log, (_) async => http.Response('', 204));
    await api.unregister('8f1c0a4e-3a63-4a0e-9a57-1f4b2f0f3c11');
    expect(log.single.method, 'DELETE');
    expect(log.single.url.path, '/devices/8f1c0a4e-3a63-4a0e-9a57-1f4b2f0f3c11');
    expect(log.single.headers['x-api-key'], key);
  });

  test('getRings parses items and passes limit and cursor', () async {
    final api = apiWith(
      log,
      (_) async => json({
        'items': [
          {
            'ringId': '01J9ZQ5X6R2B3C4D5E6F7G8H9J',
            'createdAt': '2026-10-02T10:15:03.120Z',
            'status': 'acked',
            'ackByName': 'Grandma',
            'ackAt': '2026-10-02T10:15:09.800Z',
          },
          {'ringId': '01J9ZQ0000000000000000000A', 'createdAt': '2026-10-01T08:00:00.000Z', 'status': 'ringing'},
        ],
        'nextCursor': 'eyJzayI6IngifQ',
      }),
    );
    final page = await api.getRings(limit: 20, cursor: 'abc');
    expect(log.single.method, 'GET');
    expect(log.single.url.queryParameters, {'limit': '20', 'cursor': 'abc'});
    expect(page.nextCursor, 'eyJzayI6IngifQ');
    expect(page.items, hasLength(2));
    expect(page.items.first.isAcked, isTrue);
    expect(page.items.first.ackByName, 'Grandma');
    expect(page.items.first.createdAt, DateTime.utc(2026, 10, 2, 10, 15, 3, 120));
    expect(page.items.last.isAcked, isFalse);
    expect(page.items.last.ackAt, isNull);
  });

  test('getRings without a cursor omits it, and a missing nextCursor means the last page', () async {
    final api = apiWith(log, (_) async => json({'items': <Object>[]}));
    final page = await api.getRings();
    expect(log.single.url.queryParameters, {'limit': '50'});
    expect(page.items, isEmpty);
    expect(page.nextCursor, isNull);
  });

  test('ack posts deviceId and name, and reports alreadyAcked', () async {
    final api = apiWith(
      log,
      (_) async => json({
        'ringId': '01J9ZQ5X6R2B3C4D5E6F7G8H9J',
        'status': 'acked',
        'ackByName': 'Ravi',
        'ackAt': '2026-10-02T10:15:09.800Z',
        'alreadyAcked': true,
      }),
    );
    final result = await api.ack(ringId: '01J9ZQ5X6R2B3C4D5E6F7G8H9J', deviceId: 'dev-1', name: 'Grandma');
    expect(log.single.url.path, '/rings/01J9ZQ5X6R2B3C4D5E6F7G8H9J/ack');
    expect(jsonDecode(log.single.body), {'deviceId': 'dev-1', 'name': 'Grandma'});
    expect(result.alreadyAcked, isTrue);
    expect(result.ackByName, 'Ravi');
  });

  test('a 404 on ack throws ApiException with the status and server error', () async {
    final api = apiWith(log, (_) async => json({'error': 'ring not found'}, 404));
    expect(
      () => api.ack(ringId: 'nope', deviceId: 'dev-1', name: 'Grandma'),
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 404).having((e) => e.message, 'message', 'ring not found')),
    );
  });

  test('a 403 (wrong key) throws ApiException', () async {
    final api = apiWith(log, (_) async => json({'message': 'Forbidden'}, 403));
    expect(
      api.getRings,
      throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 403).having((e) => e.message, 'message', 'Forbidden')),
    );
  });

  test('a network failure throws ApiException without a status', () async {
    final api = apiWith(log, (_) async => throw http.ClientException('connection refused'));
    expect(api.getRings, throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', isNull)));
  });
}
