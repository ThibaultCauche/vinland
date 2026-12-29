import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../widgets/user_avatar.dart';
import '../invite_people_screen.dart';
import 'admin_user_screen.dart';
import 'admin_widgets.dart';

/// Comptes du serveur et leur activite sur 30 jours.
class AdminUsersTab extends StatelessWidget {
  const AdminUsersTab({super.key, required this.service});

  final AdminService service;

  static const _days = 30;

  /// L'app interroge le serveur toutes les 5 minutes quand elle est ouverte.
  static bool _isOnline(AdminUser u, DateTime now) =>
      u.lastAccessAt != null && now.difference(u.lastAccessAt!).inMinutes < 10;

  @override
  Widget build(BuildContext context) {
    return AdminLoader<List<AdminUser>>(
      load: () => service.users(_days),
      builder: (context, users, reload) {
        final now = DateTime.now();
        final sorted = [...users]..sort((a, b) {
            final byPlays = b.plays.compareTo(a.plays);
            return byPlays != 0
                ? byPlays
                : a.username.toLowerCase().compareTo(b.username.toLowerCase());
          });
        return [
          AdminStatGrid(children: [
            AdminStat(label: 'Comptes', value: formatCount(users.length)),
            AdminStat(
                label: 'Connectés récemment',
                value:
                    formatCount(users.where((u) => _isOnline(u, now)).length)),
          ]),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: OutlinedButton.icon(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const InvitePeopleScreen()),
              ),
              icon: const Icon(Icons.person_add, size: 18),
              label: const Text("Inviter quelqu'un"),
            ),
          ),
          AdminCard(
            title: 'Activité sur $_days jours',
            child: Column(children: [
              for (final user in sorted)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: UserAvatar(username: user.username),
                  title: Text(
                      user.isAdmin ? '${user.username} · admin' : user.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white)),
                  subtitle: Text(
                      _isOnline(user, now)
                          ? 'Connecté récemment'
                          : user.lastAccessAt == null
                              ? 'Jamais connecté'
                              : 'Vu ${formatAgo(user.lastAccessAt, now)}',
                      style: const TextStyle(color: Colors.white54)),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                          '${formatCount(user.plays)} écoute'
                          '${user.plays > 1 ? 's' : ''}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 14)),
                      Text(formatListened(user.listened),
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12)),
                    ],
                  ),
                  onTap: () async {
                    final deleted = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                          builder: (_) =>
                              AdminUserScreen(service: service, user: user)),
                    );
                    if (deleted == true) await reload();
                  },
                ),
            ]),
          ),
        ];
      },
    );
  }
}
