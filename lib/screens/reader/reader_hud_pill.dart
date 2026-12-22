import 'dart:async';
import 'package:material_ui/material_ui.dart';

/// Floating ambient reading indicator displayed at the bottom of the reader
/// when controls are hidden. Displays page progress, battery, and clock
/// based on user preferences. Does NOT contain the letter "p".
class ReaderHudPill extends StatefulWidget {
  const ReaderHudPill({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.showPageNumber,
    required this.showBattery,
    required this.showClock,
    this.batteryLevel,
    this.isCharging = false,
    this.currentTime,
  });

  final int currentPage;
  final int totalPages;
  final bool showPageNumber;
  final bool showBattery;
  final bool showClock;
  final int? batteryLevel;
  final bool isCharging;
  final DateTime? currentTime;

  @override
  State<ReaderHudPill> createState() => _ReaderHudPillState();
}

class _ReaderHudPillState extends State<ReaderHudPill> {
  Timer? _clockTimer;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _now = widget.currentTime ?? DateTime.now();
    _startClockTimerIfNeeded();
  }

  @override
  void didUpdateWidget(covariant ReaderHudPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentTime != null) {
      _now = widget.currentTime!;
    }
    if (oldWidget.showClock != widget.showClock) {
      _startClockTimerIfNeeded();
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  void _startClockTimerIfNeeded() {
    _clockTimer?.cancel();
    _clockTimer = null;

    if (!widget.showClock || widget.currentTime != null) return;

    // Align to the next minute boundary, then tick every minute
    final now = DateTime.now();
    final delayToNextMinute = Duration(seconds: 60 - now.second);

    _clockTimer = Timer(delayToNextMinute, () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _clockTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!mounted) return;
        setState(() => _now = DateTime.now());
      });
    });
  }

  String _formatTime(DateTime time) {
    final hour = time.hour == 0 ? 12 : (time.hour > 12 ? time.hour - 12 : time.hour);
    final minute = time.minute.toString().padLeft(2, '0');
    final amPm = time.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $amPm';
  }

  @override
  Widget build(BuildContext context) {
    final segments = <String>[];

    if (widget.showPageNumber && widget.totalPages > 0) {
      segments.add('${widget.currentPage} / ${widget.totalPages}');
    }

    if (widget.showBattery) {
      final level = widget.batteryLevel ?? 100;
      final charging = widget.isCharging ? ' ⚡' : '';
      segments.add('$level%$charging');
    }

    if (widget.showClock) {
      final time = widget.currentTime ?? _now;
      segments.add(_formatTime(time));
    }

    if (segments.isEmpty) {
      return const SizedBox.shrink();
    }

    final displayText = segments.join(' • ');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Text(
        displayText,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          letterSpacing: 0.3,
          shadows: [
            Shadow(
              color: Color(0xD9000000),
              blurRadius: 4,
              offset: Offset(0, 1),
            ),
            Shadow(
              color: Color(0x99000000),
              blurRadius: 10,
              offset: Offset(0, 0),
            ),
          ],
        ),
      ),
    );
  }
}
