import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import 'admin_announcement_card.dart';
import 'admin_poll_form.dart';
import 'admin_widgets.dart';

typedef _MessagesData = ({
  Announcement? announcement,
  List<PollResults> polls,
});

/// Ce que l'admin envoie a tout le monde : annonce et sondages.
class AdminMessagesTab extends StatelessWidget {
  const AdminMessagesTab({super.key, required this.service});

  final AdminService service;

  Future<_MessagesData> _load() async {
    final announcement = await service.announcement();
    return (announcement: announcement, polls: await service.pollResults());
  }

  @override
  Widget build(BuildContext context) => AdminLoader<_MessagesData>(
        load: _load,
        builder: (context, data, reload) => [
          AdminAnnouncementCard(service: service, current: data.announcement),
          AdminCard(
            title: 'Sondages',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  "La question s'affiche sur l'accueil de chacun jusqu'à sa "
                  'réponse.',
                  style: TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: adminGreen,
                      foregroundColor: Colors.black),
                  onPressed: () async {
                    final created = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(
                            builder: (_) => AdminPollForm(service: service)));
                    if (created ?? false) await reload();
                  },
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Nouveau sondage'),
                ),
              ],
            ),
          ),
          for (final poll in data.polls)
            _PollCard(
                key: ValueKey(poll.id),
                poll: poll,
                service: service,
                reload: reload),
        ],
      );
}

class _PollCard extends StatelessWidget {
  const _PollCard(
      {super.key,
      required this.poll,
      required this.service,
      required this.reload});

  final PollResults poll;
  final AdminService service;
  final Future<void> Function() reload;

  Future<void> _confirm(BuildContext context, String title, String body,
      String action, Future<void> Function() run) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action)),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await run();
      await reload();
    } on AdminException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final answers = poll.answers;
    final written = answers.where((a) => a.text.isNotEmpty).toList();
    final count = answers.isEmpty
        ? 'aucune réponse'
        : '${answers.length} réponse${answers.length > 1 ? 's' : ''}';
    return AdminCard(
      title: poll.question,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${poll.closed ? 'Terminé' : 'En cours'} · $count',
              style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          for (final (i, option) in poll.options.indexed)
            _OptionResult(
              option: option,
              voters: [
                for (final a in answers)
                  if (a.choices.contains(i)) a.username,
              ],
              total: answers.length,
            ),
          if (written.isNotEmpty && poll.options.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Réponses écrites',
                  style: TextStyle(color: Colors.white70)),
            ),
          for (final a in written)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.username,
                      style:
                          const TextStyle(color: Colors.white54, fontSize: 12)),
                  Text(a.text, style: const TextStyle(color: Colors.white)),
                ],
              ),
            ),
          Wrap(alignment: WrapAlignment.end, children: [
            if (!poll.closed)
              TextButton(
                onPressed: () => _confirm(
                    context,
                    'Terminer ce sondage ?',
                    'Plus personne ne pourra répondre. Les réponses restent '
                        'visibles ici.',
                    'Terminer',
                    () => service.closePoll(poll.id)),
                child: const Text('Terminer'),
              ),
            TextButton(
              onPressed: () => _confirm(
                  context,
                  'Supprimer ce sondage ?',
                  'Ses réponses seront effacées définitivement.',
                  'Supprimer',
                  () => service.deletePoll(poll.id)),
              child: const Text('Supprimer',
                  style: TextStyle(color: Colors.redAccent)),
            ),
          ]),
        ],
      ),
    );
  }
}

/// Une reponse au choix : part des personnes, et qui l'a choisie.
class _OptionResult extends StatelessWidget {
  const _OptionResult(
      {required this.option, required this.voters, required this.total});

  final String option;
  final List<String> voters;
  final int total;

  @override
  Widget build(BuildContext context) {
    final share = total == 0 ? 0.0 : voters.length / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
                child:
                    Text(option, style: const TextStyle(color: Colors.white))),
            const SizedBox(width: 12),
            Text('${voters.length} · ${(share * 100).round()} %',
                style: const TextStyle(color: Colors.white70)),
          ]),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: share,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            color: adminGreen,
            backgroundColor: Colors.white12,
          ),
          if (voters.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(voters.join(', '),
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ),
        ],
      ),
    );
  }
}
