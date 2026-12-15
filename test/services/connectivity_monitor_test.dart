import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/services/connectivity_monitor.dart';

void main() {
  test('refresh() detects offline -> online transition when stream missed it',
      () async {
    final stream = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(stream.close);
    var current = const [ConnectivityResult.none];

    final monitor = ConnectivityMonitor(
      streamOverride: stream.stream,
      checkOverride: () async => current,
    );
    addTearDown(monitor.dispose);

    final onlineEvents = <bool>[];
    final sub = monitor.onOnline.listen(onlineEvents.add);
    addTearDown(sub.cancel);

    monitor.start();
    await Future<void>.delayed(Duration.zero);
    expect(monitor.isOnline, isFalse);
    expect(onlineEvents, isEmpty);

    // Simulate OS restoring Wi-Fi while backgrounded without firing stream.
    current = const [ConnectivityResult.wifi];
    final nowOnline = await monitor.refresh();
    expect(nowOnline, isTrue);
    expect(monitor.isOnline, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(onlineEvents, [true]);

    // Subsequent refresh while already online does not re-emit.
    await monitor.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(onlineEvents, [true]);
  });

  test('slow initial checkConnectivity does not clobber newer stream event',
      () async {
    final stream = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(stream.close);
    final initialCheck = Completer<List<ConnectivityResult>>();

    final monitor = ConnectivityMonitor(
      streamOverride: stream.stream,
      checkOverride: () => initialCheck.future,
    );
    addTearDown(monitor.dispose);

    monitor.start();
    // Stream delivers online BEFORE initial check resolves with none.
    stream.add(const [ConnectivityResult.wifi]);
    await Future<void>.delayed(Duration.zero);
    expect(monitor.isOnline, isTrue);

    initialCheck.complete(const [ConnectivityResult.none]);
    await Future<void>.delayed(Duration.zero);
    expect(monitor.isOnline, isTrue);
  });

  test('dispose before initial checkConnectivity resolves does not throw',
      () async {
    final stream = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(stream.close);
    final initialCheck = Completer<List<ConnectivityResult>>();

    final monitor = ConnectivityMonitor(
      streamOverride: stream.stream,
      checkOverride: () => initialCheck.future,
    );

    monitor.start();
    await monitor.dispose();
    initialCheck.complete(const [ConnectivityResult.wifi]);
    await Future<void>.delayed(Duration.zero);
  });
}
