import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/track.dart';
import '../providers/app_state.dart';

/// Titres a venir, en deux parties : ceux que l'utilisateur a choisis, puis
/// la suite automatique. Partagee entre QueueScreen (mobile) et
/// DesktopQueuePanel. Un titre se glisse d'une partie a l'autre.
class QueueReorderableList extends StatelessWidget {
  final List<Track> queue;
  final int chosenCount;
  final bool shrinkWrap;
  final EdgeInsets headerPadding;
  final EdgeInsets? padding;

  /// [listIndex] sert a la poignee (ReorderableDragStartListener), [index]
  /// est la position dans la file.
  final Widget Function(
      BuildContext context, Track track, int index, int listIndex) itemBuilder;

  const QueueReorderableList({
    super.key,
    required this.queue,
    required this.chosenCount,
    required this.itemBuilder,
    this.shrinkWrap = false,
    this.headerPadding = EdgeInsets.zero,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final automatic = queue.length - chosenCount;
    // Position du titre « Suite automatique » dans la liste : il se place
    // entre les deux parties, donc seulement si les deux existent.
    final divider = chosenCount > 0 && automatic > 0 ? chosenCount : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (chosenCount > 0)
          _SectionHeader(
            text: 'Ta file d\'attente ($chosenCount)',
            padding: headerPadding,
            onClear: state.clearChosenQueue,
          )
        else
          _SectionHeader(
              text: 'Suite automatique ($automatic)', padding: headerPadding),
        Flexible(
          child: ReorderableListView.builder(
            shrinkWrap: shrinkWrap,
            padding: padding,
            // Poignees posees a la main : l'intertitre ne se deplace pas.
            buildDefaultDragHandles: false,
            itemCount: queue.length + (divider == null ? 0 : 1),
            onReorderItem: (from, to) {
              final move = queueMove(from, to, divider: divider);
              state.reorderQueue(move.from, move.to, chosen: move.chosen);
            },
            itemBuilder: (context, i) {
              if (i == divider) {
                return _SectionHeader(
                  key: const ValueKey('queue-automatic'),
                  text: 'Suite automatique ($automatic)',
                  padding: headerPadding,
                );
              }
              final index = divider != null && i > divider ? i - 1 : i;
              return ReorderableDelayedDragStartListener(
                key: ValueKey('queue-$index-${queue[index].id}'),
                index: i,
                child: itemBuilder(context, queue[index], index, i),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Traduit un deplacement dans la liste affichee (intertitre compris, en
/// position [divider]) en deplacement dans la file. Depose au-dessus de
/// l'intertitre, un titre devient choisi ; en dessous, automatique.
@visibleForTesting
({int from, int to, bool? chosen}) queueMove(int from, int to, {int? divider}) {
  if (divider == null) return (from: from, to: to, chosen: null);
  // Une fois le titre retire de la liste, l'intertitre a pu remonter.
  final dividerAfter = from < divider ? divider - 1 : divider;
  final chosen = to <= dividerAfter;
  return (
    from: from > divider ? from - 1 : from,
    to: chosen ? to : to - 1,
    chosen: chosen,
  );
}

class _SectionHeader extends StatelessWidget {
  final String text;
  final EdgeInsets padding;
  final VoidCallback? onClear;
  const _SectionHeader(
      {super.key, required this.text, required this.padding, this.onClear});

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: SizedBox(
          height: 40,
          child: Row(
            children: [
              Expanded(
                child: Text(text,
                    style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
              if (onClear != null)
                TextButton(
                  onPressed: onClear,
                  child: const Text('Vider',
                      style: TextStyle(color: Color(0xFF1DB954))),
                ),
            ],
          ),
        ),
      );
}
