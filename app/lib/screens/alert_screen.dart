import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:vibration/vibration.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../router.dart';
import '../services/api.dart';
import '../services/notifications.dart';
import '../services/push.dart';
import '../theme.dart';
import '../widgets/ripple_bell.dart';

enum _Phase { ringing, sending, done }

/// Full-screen "Someone is at the door" alert (FR-43, FR-45, FR-46, FR-47, NFR-10, design §5.9).
class AlertScreen extends StatefulWidget {
  const AlertScreen({super.key, required this.ring, this.vibrate = true});

  final RingPayload ring;

  /// Off in widget tests, where there's no vibration plugin.
  final bool vibrate;

  @override
  State<AlertScreen> createState() => _AlertScreenState();
}

class _AlertScreenState extends State<AlertScreen> with SingleTickerProviderStateMixin {
  static const _closeAfter = 5;

  late final AnimationController _breath = AnimationController(vsync: this, duration: const Duration(seconds: 2));
  StreamSubscription<PushEvent>? _pushSub;
  Timer? _timeout;
  Timer? _tick;
  _Phase _phase = _Phase.ringing;
  String _doneTitle = 'Thank you';
  String? _doneNote;
  int _closingIn = _closeAfter;

  @override
  void initState() {
    super.initState();
    activeAlertRingId = widget.ring.ringId;
    WakelockPlus.enable().ignore();
    _startVibration();
    // FR-43: vibrate for 7 s, like the notification's sound, then go quiet. The screen stays up
    // until it's acknowledged.
    _timeout = Timer(alarmRingDuration, _stopAlerting);
    _tick = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));
    _pushSub = pushEvents.listen((event) {
      if (event is AckEvent && event.ringId == widget.ring.ringId && _phase == _Phase.ringing) {
        _finish(event.ackByName.isEmpty ? 'Thank you' : 'Seen by ${event.ackByName}');
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // "Remove animations" (design §5.9): static gradient. Sound and vibration still play.
    if (MediaQuery.disableAnimationsOf(context)) {
      _breath.stop();
    } else if (!_breath.isAnimating) {
      _breath.repeat(reverse: true);
    }
  }

  void _startVibration() {
    if (!widget.vibrate) return;
    // The alarm pattern plus a 1 s pause, looped from the start.
    Vibration.vibrate(pattern: [...alarmVibration, 1000], repeat: 0).ignore();
  }

  void _stopAlerting() {
    _timeout?.cancel();
    if (widget.vibrate) Vibration.cancel().ignore();
  }

  Future<void> _acknowledge() async {
    if (_phase != _Phase.ringing) return;
    _stopAlerting();
    setState(() => _phase = _Phase.sending);
    var title = 'Thank you';
    String? note;
    try {
      final result = await acknowledgeRing(widget.ring);
      if (result.alreadyAcked) title = 'Seen by ${result.ackByName}';
    } on ApiException catch (e) {
      // Already gone from the server (e.g. a very old notification): nothing else to tell.
      if (e.statusCode != 404) note = "Couldn't reach the other phones. They may keep ringing.";
    }
    if (mounted) _finish(title, note: note);
  }

  /// Done screen: teal, ✔, the title, then closes after 5 s (design §5.9).
  void _finish(String title, {String? note}) {
    _stopAlerting();
    notifications.cancelForRing(widget.ring.ringId).ignore();
    _tick?.cancel();
    setState(() {
      _phase = _Phase.done;
      _doneTitle = title;
      _doneNote = note;
      _closingIn = _closeAfter;
    });
    _tick = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_closingIn <= 1) {
        timer.cancel();
        closeAlert(context);
      } else {
        setState(() => _closingIn--);
      }
    });
  }

  @override
  void dispose() {
    if (activeAlertRingId == widget.ring.ringId) activeAlertRingId = null;
    _stopAlerting();
    _tick?.cancel();
    _pushSub?.cancel();
    _breath.dispose();
    WakelockPlus.disable().ignore();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back doesn't silently dismiss a ringing alarm; the button is the way out.
      canPop: _phase == _Phase.done,
      // Light status-bar icons on the orange and teal backgrounds.
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(body: _phase == _Phase.done ? _buildDone() : _buildRinging()),
      ),
    );
  }

  Widget _buildRinging() {
    final animate = !MediaQuery.disableAnimationsOf(context);
    final colors = SilentRingColors.of(context).alertGradient;
    return AnimatedBuilder(
      animation: _breath,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_breath.value);
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color.lerp(colors[0], colors[1], t)!, Color.lerp(colors[1], colors[0], t)!],
            ),
          ),
          child: child,
        );
      },
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 30),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 4, child: FittedBox(child: RippleBell(animate: animate))),
              const SizedBox(height: 8),
              Expanded(
                flex: 3,
                child: Semantics(
                  header: true,
                  liveRegion: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('Someone is at\nthe door', textAlign: TextAlign.center, style: AppText.alertTitle),
                  ),
                ),
              ),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    _timeLabel(widget.ring.ts, DateTime.now()),
                    style: AppText.body.copyWith(fontSize: 22, color: Colors.white.withValues(alpha: 0.92)),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _SeenButton(sending: _phase == _Phase.sending, onPressed: _acknowledge),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDone() {
    return ColoredBox(
      color: kSuccess,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              const Expanded(
                flex: 3,
                child: FittedBox(child: Icon(Icons.check_circle_rounded, size: 140, color: Colors.white)),
              ),
              Expanded(
                flex: 2,
                child: Semantics(
                  liveRegion: true,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(_doneTitle, textAlign: TextAlign.center, style: AppText.alertTitle),
                  ),
                ),
              ),
              if (_doneNote != null)
                Text(
                  _doneNote!,
                  textAlign: TextAlign.center,
                  style: AppText.body.copyWith(color: Colors.white),
                ),
              const SizedBox(height: 12),
              Text(
                'Closing in $_closingIn s',
                textAlign: TextAlign.center,
                style: AppText.body.copyWith(color: Colors.white.withValues(alpha: 0.9)),
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  /// "10:15 AM · just now" / "· 3 min ago".
  static String _timeLabel(DateTime ts, DateTime now) {
    final minutes = now.difference(ts).inMinutes;
    final ago = minutes < 1 ? 'just now' : '$minutes min ago';
    return '${DateFormat.jm().format(ts.toLocal())} · $ago';
  }
}

/// The 88 dp white pill button "✓ I've seen it" (design §5.9, NFR-10).
class _SeenButton extends StatelessWidget {
  const _SeenButton({required this.sending, required this.onPressed});

  final bool sending;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 88, maxHeight: 88),
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: kPrimary,
          disabledBackgroundColor: Colors.white.withValues(alpha: 0.85),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
          elevation: 6,
          shadowColor: const Color(0x33000000),
          padding: const EdgeInsets.symmetric(horizontal: 18),
        ),
        onPressed: sending ? null : onPressed,
        child: sending
            ? const SizedBox.square(dimension: 36, child: CircularProgressIndicator(strokeWidth: 4))
            : FittedBox(
                fit: BoxFit.scaleDown,
                child: Text("✓ I've seen it", style: AppText.alertButton),
              ),
      ),
    );
  }
}
