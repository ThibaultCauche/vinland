import 'package:flutter/material.dart';

import '../../services/admin_service.dart';
import '../../widgets/app_background.dart';
import 'admin_downloads_tab.dart';
import 'admin_messages_tab.dart';
import 'admin_overview_tab.dart';
import 'admin_server_tab.dart';
import 'admin_users_tab.dart';
import 'admin_widgets.dart';

/// Espace admin : visible seulement pour un compte administrateur du serveur
/// (voir _AdminTiles dans settings_screen.dart), et verifie par le NAS a
/// chaque demande.
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, this.service});

  final AdminService? service;

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminScreenState extends State<AdminScreen> {
  late final _service = widget.service ?? AdminService();

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: PlatformBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            iconTheme: const IconThemeData(color: Colors.white),
            title: const Text('Espace admin',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.bold)),
            bottom: const TabBar(
              // Cinq titres ne tiennent pas sur un petit telephone.
              isScrollable: true,
              tabAlignment: TabAlignment.center,
              indicatorColor: adminGreen,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white54,
              labelPadding: EdgeInsets.symmetric(horizontal: 12),
              tabs: [
                Tab(text: 'Aperçu'),
                Tab(text: 'Comptes'),
                Tab(text: 'Demandes'),
                Tab(text: 'Messages'),
                Tab(text: 'Serveur'),
              ],
            ),
          ),
          body: TabBarView(children: [
            AdminOverviewTab(service: _service),
            AdminUsersTab(service: _service),
            AdminDownloadsTab(service: _service),
            AdminMessagesTab(service: _service),
            AdminServerTab(service: _service),
          ]),
        ),
      ),
    );
  }
}
