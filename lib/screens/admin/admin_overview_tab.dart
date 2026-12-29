import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/admin_service.dart';
import 'admin_widgets.dart';

/// Activite de toute la plateforme sur 7, 30 ou 90 jours.
class AdminOverviewTab extends StatefulWidget {
  const AdminOverviewTab({super.key, required this.service});

  final AdminService service;

  @override
  State<AdminOverviewTab> createState() => _AdminOverviewTabState();
}

class _AdminOverviewTabState extends State<AdminOverviewTab> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    return AdminLoader<AdminOverview>(
      load: () => widget.service.overview(_days),
      builder: (context, data, reload) {
        final totals = data.totals, previous = data.previous;
        final since = data.since;
        return [
          AdminPeriodChips(
            days: _days,
            onChanged: (days) {
              setState(() => _days = days);
              reload();
            },
          ),
          if (since == null)
            const AdminCard(
              child: Text(
                'Aucune écoute mesurée pour le moment. Les statistiques se '
                'remplissent dès que les appareils ont cette version de '
                "l'app.",
                style: TextStyle(color: Colors.white70),
              ),
            ),
          AdminStatGrid(children: [
            AdminStat(
                label: 'Écoutes',
                value: formatCount(totals.plays),
                now: totals.plays,
                before: previous?.plays),
            AdminStat(
                label: "Temps d'écoute",
                value: formatListened(totals.listened),
                now: totals.listened.inSeconds,
                before: previous?.listened.inSeconds),
            AdminStat(
                label: 'Auditeurs actifs',
                value: formatCount(totals.listeners),
                now: totals.listeners,
                before: previous?.listeners),
            AdminStat(
                label: 'Titres demandés',
                value: formatCount(totals.downloads),
                now: totals.downloads,
                before: previous?.downloads),
          ]),
          if (since != null) ...[
            AdminDaysCard(days: data.perDay, showListeners: true),
            AdminCard(
              title: 'Heures de la journée',
              child: AdminBarChart(
                values: data.perHour,
                labelOf: (i) =>
                    '$i h – ${i + 1} h · ${formatPlays(data.perHour[i])}',
                axisLabels: const ['0 h', '6 h', '12 h', '18 h', '24 h'],
              ),
            ),
            if (data.topTracks.isNotEmpty)
              AdminCard(
                  title: 'Titres les plus écoutés',
                  child: AdminRanking(items: data.topTracks)),
            if (data.topArtists.isNotEmpty)
              AdminCard(
                  title: 'Artistes les plus écoutés',
                  child: AdminRanking(items: data.topArtists)),
            Text(
              'Mesuré depuis le ${DateFormat('dd/MM/yyyy').format(since)}, sur '
              'les appareils à jour. Une écoute compte après 30 secondes.',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        ];
      },
    );
  }
}
