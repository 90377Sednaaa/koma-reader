import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/fixtures/anilist/$name.json').readAsStringSync())
        as Map<String, dynamic>;

/// AniList serves JSON as UTF-8 (fixtures carry non-ASCII native titles);
/// without the charset header http.Response would encode as latin-1.
http.Response _jsonOk(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

class _Clock {
  DateTime now = DateTime(2026, 8, 24);
}

void main() {
  late _Clock clock;
  late List<Duration> sleeps;
  late List<http.Request> requests;

  AniListApiClient build(http.Client client) => AniListApiClient(
        client: client,
        now: () => clock.now,
        sleep: (d) async {
          sleeps.add(d);
          clock.now = clock.now.add(d);
        },
      );

  setUp(() {
    clock = _Clock();
    sleeps = [];
    requests = [];
  });

  test('a hung request times out and does not wedge the serialized queue',
      () async {
    final api = AniListApiClient(
      client: MockClient((_) => Completer<http.Response>().future),
      now: () => clock.now,
      sleep: (d) async {},
      minInterval: Duration.zero,
      requestTimeout: const Duration(milliseconds: 20),
    );

    // Both calls must fail fast; if the first one wedged the queue the
    // second would never complete at all.
    await expectLater(
      api.fetchViewer('tok'),
      throwsA(isA<AniListApiException>().having(
        (e) => e.message,
        'message',
        contains('timed out'),
      )),
    );
    await expectLater(
      api.fetchViewer('tok'),
      throwsA(isA<AniListApiException>()),
    );
  });

  test('fetchViewer sends bearer auth and parses the envelope', () async {
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk(_fixture('viewer'));
    }));

    final viewer = await api.fetchViewer('tok123');

    expect(viewer.name, 'KomaReader');
    expect(requests.single.headers['Authorization'], 'Bearer tok123');
    expect(requests.single.headers['Content-Type'], contains('application/json'));
    final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(body['query'], contains('Viewer'));
  });

  test('enforces the minimum interval between requests', () async {
    final api = build(MockClient(
        (request) async => _jsonOk(_fixture('viewer'))));

    await api.fetchViewer('t');
    await api.fetchViewer('t');

    // The second call fired immediately after the first -> it must have
    // slept roughly one full minInterval.
    expect(sleeps, isNotEmpty);
    expect(sleeps.last, greaterThanOrEqualTo(const Duration(milliseconds: 2000)));
  });

  test('serializes concurrent calls so posts never interleave', () async {
    final events = <String>[];
    final api = build(MockClient((request) async {
      events.add('start');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      events.add('end');
      return _jsonOk(_fixture('viewer'));
    }));

    await Future.wait([api.fetchViewer('t'), api.fetchViewer('t')]);

    // The second POST may not leave the client until the first response
    // landed - the tail chain must queue, never pipeline.
    expect(events, ['start', 'end', 'start', 'end']);
  });

  test('priority requests jump ahead of normal queued requests', () async {
    final executionOrder = <String>[];
    final completers = <String, Completer<void>>{
      'first': Completer<void>(),
      'second': Completer<void>(),
      'priority': Completer<void>(),
    };

    final api = build(MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final search = body['variables']?['search'] as String? ?? 'viewer';
      executionOrder.add(search);
      if (completers.containsKey(search)) {
        await completers[search]!.future;
      }
      return _jsonOk(_fixture('viewer'));
    }));

    // Start first request (takes the in-flight slot)
    final f1 = api.searchMediaRich(query: 'first', priority: false);
    // Queue second request with normal priority
    final f2 = api.searchMediaRich(query: 'second', priority: false);
    // Queue priority request (should jump ahead of 'second')
    final fp = api.searchMediaRich(query: 'priority', priority: true);

    // Complete first request
    completers['first']!.complete();
    await f1;

    // After first completes, priority request must execute next, before second
    completers['priority']!.complete();
    await fp;

    completers['second']!.complete();
    await f2;

    expect(executionOrder, ['first', 'priority', 'second']);
  });

  test('429 surfaces a typed rate-limit error with Retry-After', () async {
    final api = build(MockClient((request) async => http.Response(
        '{"errors":[{"message":"Too Many Requests"}]}',
        429,
        headers: {'retry-after': '30'})));

    await expectLater(
      api.fetchViewer('t'),
      throwsA(isA<AniListRateLimitException>()
          .having((e) => e.retryAfter, 'retryAfter',
              const Duration(seconds: 30))),
    );
  });

  test('invalid token surfaces a typed auth error', () async {
    final api = build(MockClient(
        (request) async => http.Response(
            '{"errors":[{"message":"Invalid token","status":400}]}', 400)));

    await expectLater(api.fetchViewer('bad'), throwsA(isA<AniListAuthException>()));
  });

  test('401 surfaces a typed auth error', () async {
    final api = build(MockClient(
        (request) async => http.Response(
            '{"errors":[{"message":"Unauthorized"}]}', 401)));

    await expectLater(api.fetchViewer('t'), throwsA(isA<AniListAuthException>()));
  });

  test('plain 400 without invalid token stays a generic API error', () async {
    final api = build(MockClient((request) async => http.Response(
        '{"errors":[{"message":"Validation failed"}]}', 400)));

    await expectLater(
      api.fetchViewer('t'),
      throwsA(isA<AniListApiException>()
          .having((e) => e.statusCode, 'statusCode', 400)
          // Exactly generic: must NOT degrade into the Reconnect-mapping
          // auth error that a 401 or an "Invalid token" message produces.
          .having((e) => e.runtimeType, 'runtimeType', AniListApiException)),
    );
  });

  test('other failures surface generic API errors', () async {
    final api = build(MockClient(
        (request) async => http.Response('boom', 502)));

    await expectLater(
      api.fetchViewer('t'),
      throwsA(isA<AniListApiException>()
          .having((e) => e.statusCode, 'statusCode', 502)),
    );
  });

  test('GraphQL errors envelope becomes an API exception', () async {
    final api = build(MockClient((request) async =>
        http.Response('{"errors":[{"message":"Not Found"}]}', 200)));

    await expectLater(
      api.fetchViewer('t'),
      throwsA(isA<AniListApiException>().having(
          (e) => e.message, 'message', contains('Not Found'))),
    );
  });

  test('saveEntry posts typed status and progress variables', () async {
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk(_fixture('save_entry'));
    }));

    await api.saveEntry(
      accessToken: 't',
      mediaId: 30013,
      progress: 25,
      status: TrackerStatus.reading,
    );

    final body =
        jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(body['query'], contains('SaveMediaListEntry'));
    final vars = body['variables'] as Map<String, dynamic>;
    expect(vars['mediaId'], 30013);
    expect(vars['progress'], 25);
    expect(vars['status'], 'CURRENT');
  });

  test('saveEntry omits progress and status variables when null', () async {
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk(_fixture('save_entry'));
    }));

    await api.saveEntry(accessToken: 't', mediaId: 30013);

    final vars = jsonDecode(requests.single.body)['variables']
        as Map<String, dynamic>;
    expect(vars.containsKey('progress'), isFalse);
    expect(vars.containsKey('status'), isFalse);
    expect(vars.containsKey('scoreRaw'), isFalse);
    expect(vars['mediaId'], 30013);
  });

  test('saveEntry sends clamped scoreRaw when rating is provided', () async {
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk({
        'data': {
          'SaveMediaListEntry': {
            'id': 1,
            'mediaId': 30013,
            'status': 'CURRENT',
            'progress': 10,
            'score': 85,
          }
        }
      });
    }));

    await api.saveEntry(accessToken: 't', mediaId: 30013, scoreRaw: 85);

    final vars = jsonDecode(requests.single.body)['variables']
        as Map<String, dynamic>;
    expect(vars['mediaId'], 30013);
    expect(vars['scoreRaw'], 85);
    expect(vars.containsKey('progress'), isFalse);
  });

  test('fetchLibrary posts the library query with userId', () async {
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk(_fixture('library'));
    }));

    final entries = await api.fetchLibrary(accessToken: 't', userId: 845211);

    expect(entries, hasLength(3));
    final vars = jsonDecode(requests.single.body)['variables']
        as Map<String, dynamic>;
    expect(vars['userId'], 845211);
  });

  test('media search does not exclude adult entries', () async {
    // Saved sources can carry adult manga; filtering them out of the
    // identification search makes those titles impossible to auto-track.
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk({
        'data': {
          'Page': {'media': []}
        }
      });
    }));

    await api.searchMedia(query: 'Deliheal Yondara Moto Doukyuusei ga Kita');

    final query = jsonDecode(requests.single.body)['query'] as String;
    expect(query, isNot(contains('isAdult: false')));
  });

  group('exchangeAuthorizationCode', () {
    test('posts form-encoded grant to the token endpoint and returns '
        'the access token', () async {
      final api = build(MockClient((request) async {
        requests.add(request);
        return _jsonOk({
          'access_token': 'tok999',
          'expires_in': 31536000,
          'token_type': 'Bearer',
        });
      }));

      final token = await api.exchangeAuthorizationCode(
          code: 'ABC', clientId: '12345', clientSecret: 'sekrit');

      expect(token, 'tok999');
      final request = requests.single;
      expect(request.url.toString(),
          'https://anilist.co/api/v2/oauth/token');
      expect(request.headers['Content-Type'],
          'application/x-www-form-urlencoded');
      // No bearer header on the exchange.
      expect(request.headers.containsKey('Authorization'), isFalse);
      expect(request.body,
          'grant_type=authorization_code'
          '&client_id=12345'
          '&client_secret=sekrit'
          '&redirect_uri=koma%3A%2F%2Fanilist'
          '&code=ABC');
    });

    test('error envelope becomes a generic API exception', () async {
      final api = build(MockClient((request) async => _jsonOk({
            'errors': [
              {'message': 'Invalid code'}
            ],
          })));

      await expectLater(
        api.exchangeAuthorizationCode(code: 'bad', clientSecret: 's'),
        throwsA(isA<AniListApiException>()
            .having((e) => e.message, 'message', 'Invalid code')),
      );
    });

    test('success envelope without access_token is rejected', () async {
      final api = build(MockClient((request) async => _jsonOk({
            'token_type': 'Bearer',
          })));

      await expectLater(
        api.exchangeAuthorizationCode(code: 'c', clientSecret: 's'),
        throwsA(isA<AniListApiException>()),
      );
    });
  });

  group('transport failures', () {
    test('wraps ClientException in AniListApiException and keeps queue alive',
        () async {
      var attempt = 0;
      final api = build(MockClient((_) async {
        attempt++;
        if (attempt == 1) {
          throw http.ClientException('Connection closed before full header');
        }
        return _jsonOk(_fixture('viewer'));
      }));

      await expectLater(
        api.fetchViewer('tok'),
        throwsA(isA<AniListApiException>()
            .having((e) => e.message, 'message', contains('Network error'))),
      );
      final viewer = await api.fetchViewer('tok');
      expect(viewer.name, 'KomaReader');
    });

    test('wraps SocketException in AniListApiException', () async {
      final api = build(MockClient((_) async {
        throw const SocketException('Failed host lookup');
      }));

      await expectLater(
        api.fetchViewer('tok'),
        throwsA(isA<AniListApiException>()
            .having((e) => e.message, 'message', contains('Network error'))),
      );
    });
  });

  test('searchMediaRichBatch queries multiple titles in one GraphQL request and maps results by query', () async {
    final api = build(MockClient((request) async {
      requests.add(request);
      return _jsonOk({
        'data': {
          'q0': {
            'media': [
              {
                'id': 1,
                'countryOfOrigin': 'KR',
                'format': 'MANGA',
                'title': {'english': 'Solo Leveling', 'romaji': 'Na Honjaman Rebeleop'},
                'genres': ['Action'],
                'coverImage': {'large': 'https://s4.anilist.co/1.jpg'},
              }
            ],
          },
          'q1': {
            'media': [
              {
                'id': 2,
                'countryOfOrigin': 'CN',
                'format': 'MANGA',
                'title': {'english': 'Tales of Demons and Gods', 'romaji': 'Yao Shen Ji'},
                'genres': ['Fantasy'],
                'coverImage': {'large': 'https://s4.anilist.co/2.jpg'},
              }
            ],
          },
        }
      });
    }));

    final results = await api.searchMediaRichBatch(
      ['Solo Leveling', 'Tales of Demons and Gods', 'Solo Leveling'],
    );

    expect(requests, hasLength(1));
    final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(body['query'], contains('q0: Page'));
    expect(body['query'], contains('q1: Page'));
    expect(results['Solo Leveling']!.single.format, 'Manhwa');
    expect(results['Tales of Demons and Gods']!.single.format, 'Manhua');
  });

  test('searchMediaRich and fetchMediaRichById unwrap the GraphQL data envelope', () async {
    final api = build(MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      if (query.contains('Media(id:')) {
        return _jsonOk({
          'data': {
            'Media': {
              'id': 108635,
              'countryOfOrigin': 'JP',
              'format': 'MANGA',
              'title': {'english': 'Frieren'},
              'genres': ['Adventure'],
              'coverImage': {'large': 'https://s4.anilist.co/f.jpg'},
            }
          }
        });
      }
      return _jsonOk({
        'data': {
          'Page': {
            'media': [
              {
                'id': 108635,
                'countryOfOrigin': 'JP',
                'format': 'MANGA',
                'title': {'english': 'Frieren'},
                'genres': ['Adventure'],
                'coverImage': {'large': 'https://s4.anilist.co/f.jpg'},
              }
            ]
          }
        }
      });
    }));

    final list = await api.searchMediaRich(query: 'Frieren');
    expect(list, hasLength(1));
    expect(list.single.id, 108635);

    final byId = await api.fetchMediaRichById(id: 108635);
    expect(byId, isNotNull);
    expect(byId!.id, 108635);
  });

  group('adaptive rate-limit pacing', () {
    test('speeds up when server advertises healthy 90 req/min budget', () async {
      final api = build(MockClient((request) async => http.Response(
            jsonEncode(_fixture('viewer')),
            200,
            headers: const {
              'content-type': 'application/json; charset=utf-8',
              'x-ratelimit-limit': '90',
              'x-ratelimit-remaining': '85',
            },
          )));

      await api.fetchViewer('t');
      await api.fetchViewer('t');

      // 60000 / 90 * 1.15 ≈ 767ms — much faster than the 2100ms fallback.
      expect(sleeps, hasLength(1));
      expect(sleeps.single.inMilliseconds, greaterThanOrEqualTo(700));
      expect(sleeps.single.inMilliseconds, lessThan(1000));
    });

    test('slows down automatically when AniList drops to 30 req/min', () async {
      final api = build(MockClient((request) async => http.Response(
            jsonEncode(_fixture('viewer')),
            200,
            headers: const {
              'content-type': 'application/json; charset=utf-8',
              'x-ratelimit-limit': '30',
              'x-ratelimit-remaining': '25',
            },
          )));

      await api.fetchViewer('t');
      await api.fetchViewer('t');

      // 60000 / 30 * 1.15 = 2300ms — safely stays under 30 req/min.
      expect(sleeps, hasLength(1));
      expect(sleeps.single.inMilliseconds, greaterThanOrEqualTo(2200));
    });

    test('pauses proactively until x-ratelimit-reset when remaining hits 0',
        () async {
      final resetSec = (clock.now.millisecondsSinceEpoch ~/ 1000) + 12;
      var call = 0;
      final api = build(MockClient((request) async {
        call++;
        return http.Response(
          jsonEncode(_fixture('viewer')),
          200,
          headers: {
            'content-type': 'application/json; charset=utf-8',
            'x-ratelimit-limit': '30',
            'x-ratelimit-remaining': call == 1 ? '0' : '29',
            'x-ratelimit-reset': '$resetSec',
          },
        );
      }));

      await api.fetchViewer('t');
      await api.fetchViewer('t');

      expect(sleeps.first, const Duration(seconds: 12));
    });

    test('429 sets cooldown so subsequent queued calls wait before firing',
        () async {
      var call = 0;
      final api = build(MockClient((request) async {
        call++;
        if (call == 1) {
          return http.Response(
            '{"errors":[{"message":"Too Many Requests"}]}',
            429,
            headers: const {'retry-after': '15'},
          );
        }
        return _jsonOk(_fixture('viewer'));
      }));

      await expectLater(
        api.fetchViewer('t'),
        throwsA(isA<AniListRateLimitException>()),
      );
      await api.fetchViewer('t');

      expect(sleeps, contains(const Duration(seconds: 15)));
    });
  });
}
