/// Pure max-progress reconciliation between the app and a tracker entry
/// (spec: "Max-progress wins"). No I/O, no clocks - everything needed comes
/// in as arguments so both sync directions and tests share one policy.
library;

class TrackerFieldValues {
  const TrackerFieldValues({
    required this.progress,
    required this.progressVolumes,
    required this.statusRaw,
    this.score100 = 0,
  });

  final int progress;
  final int progressVolumes;
  final String statusRaw;
  final double score100;
}

class Reconciliation {
  const Reconciliation({
    required this.applyRemote,
    this.pushProgress,
    this.pushStatusRaw,
    required this.diverged,
    required this.localWon,
  });

  final int? pushProgress;
  final String? pushStatusRaw;
  final TrackerFieldValues applyRemote;
  final bool diverged;
  final bool localWon;
}

Reconciliation reconcileTrackerEntry({
  required TrackerFieldValues remote,
  required int cachedRemoteProgress,
  required String cachedRemoteStatusRaw,
  required int localProgress,
  required int lastPushedProgress,
  required bool syncStatus,
}) {
  final remoteAdvanced = remote.progress > cachedRemoteProgress;
  final localAdvanced = localProgress > lastPushedProgress;
  // Both sides moving on their own is report-worthy even when they land on
  // the same value - ties still resolve quietly (no push) but did diverge.
  final diverged = remoteAdvanced && localAdvanced;

  // Push only genuine local advances beyond anything AniList knows.
  final pushTarget =
      localProgress > remote.progress ? localProgress : null;

  // Effective position never regresses, whichever way the wind blew.
  final effective = [localProgress, remote.progress, cachedRemoteProgress]
      .reduce((a, b) => a > b ? a : b);

  final statusChangedRemotely = remote.statusRaw != cachedRemoteStatusRaw;
  final status = syncStatus && statusChangedRemotely
      ? remote.statusRaw
      : cachedRemoteStatusRaw;

  return Reconciliation(
    applyRemote: TrackerFieldValues(
      progress: effective,
      progressVolumes:
          remote.progressVolumes > 0 ? remote.progressVolumes : 0,
      statusRaw: status,
      score100: remote.score100,
    ),
    pushProgress: pushTarget,
    pushStatusRaw:
        statusChangedRemotely || pushTarget != null ? status : null,
    diverged: diverged,
    localWon: localProgress >= effective,
  );
}
