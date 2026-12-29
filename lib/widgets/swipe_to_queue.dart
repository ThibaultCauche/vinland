import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../providers/app_state.dart';
import 'app_messenger.dart';

/// Glisser une ligne de titre vers la droite l'ajoute a la file d'attente,
/// comme le bouton du menu. La ligne revient ensuite a sa place.
class SwipeToQueue extends StatefulWidget {
  final Track track;
  final Widget child;
  const SwipeToQueue({super.key, required this.track, required this.child});

  /// Distance a partir de laquelle relacher ajoute le titre.
  static const double threshold = 72;
  static const double _maxOffset = 112;

  @override
  State<SwipeToQueue> createState() => _SwipeToQueueState();
}

class _SwipeToQueueState extends State<SwipeToQueue>
    with SingleTickerProviderStateMixin {
  late final AnimationController _offset = AnimationController(
      vsync: this,
      upperBound: SwipeToQueue._maxOffset,
      duration: const Duration(milliseconds: 180));

  bool get _armed => _offset.value >= SwipeToQueue.threshold;

  void _onUpdate(DragUpdateDetails details) {
    final wasArmed = _armed;
    _offset.value += details.primaryDelta ?? 0;
    if (_armed && !wasArmed) HapticFeedback.selectionClick();
  }

  void _release({required bool add}) {
    if (add && _armed) {
      context.read<AppState>().addToQueue(widget.track);
      showAppMessage('"${widget.track.title}" ajouté à la file');
    }
    _offset.animateTo(0, curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      gestures: {
        _RightDragRecognizer:
            GestureRecognizerFactoryWithHandlers<_RightDragRecognizer>(
          _RightDragRecognizer.new,
          (r) => r
            ..onUpdate = _onUpdate
            ..onEnd = ((_) => _release(add: true))
            ..onCancel = (() => _release(add: false)),
        ),
      },
      child: AnimatedBuilder(
        animation: _offset,
        child: widget.child,
        builder: (context, child) => Stack(
          children: [
            if (_offset.value > 0)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: _offset.value,
                child: ClipRect(
                  child: ColoredBox(
                    color: _armed
                        ? const Color(0xFF1DB954)
                        : const Color(0xFF2A2A2A),
                    child: const Icon(Icons.queue_music, color: Colors.white),
                  ),
                ),
              ),
            Transform.translate(offset: Offset(_offset.value, 0), child: child),
          ],
        ),
      ),
    );
  }
}

/// Ne prend que les gestes vers la droite : vers la gauche, le geste reste
/// au changement d'onglet (« Titres likes » dans la bibliotheque).
class _RightDragRecognizer extends HorizontalDragGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
          PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved > 0 &&
      super.hasSufficientGlobalDistanceToAccept(
          pointerDeviceKind, deviceTouchSlop);
}
