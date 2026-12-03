import 'dart:async';

/// Which politeness lane a request belongs to.
///
/// Interactive work is anything the user is waiting on right now: a feed the
/// Home skeleton gates on, the chapter list behind a Detail tap, the page list
/// behind "Continue". Background work is speculative: secondary Home rails,
/// update sweeps, mirror discovery.
enum ScrapePriority { interactive, background }

const Object _kScrapePriorityZoneKey = #komaScrapePriority;

/// The lane the current async context belongs to. Zones propagate through
/// `await`, `Future.wait` and `unawaited`, so wrapping a provider method is
/// enough to reclassify every request it makes.
ScrapePriority get currentScrapePriority =>
    (Zone.current[_kScrapePriorityZoneKey] as ScrapePriority?) ??
    ScrapePriority.interactive;

/// Runs [action] with its requests classified as [priority].
Future<T> runWithScrapePriority<T>(
  ScrapePriority priority,
  Future<T> Function() action,
) =>
    runZoned(action, zoneValues: {_kScrapePriorityZoneKey: priority});
