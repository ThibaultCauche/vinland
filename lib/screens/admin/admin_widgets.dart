import 'dart:math';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../services/admin_service.dart';

const adminGreen = Color(0xFF1DB954);
const _cardColor = Color(0xE61E1E1E);

/// « 1 284 » : espace fine insecable entre les milliers.
String formatCount(int n) => n
    .toString()
    .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '\u202f');

String formatPlays(int n) => '${formatCount(n)} écoute${n > 1 ? 's' : ''}';

String formatListened(Duration d) => d.inMinutes < 60
    ? '${d.inMinutes} min'
    : d.inHours < 100
        ? '${d.inHours} h ${(d.inMinutes % 60).toString().padLeft(2, '0')}'
        : '${formatCount(d.inHours)} h';

String formatBytes(int bytes) {
  const units = ['o', 'Ko', 'Mo', 'Go', 'To'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1000 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  final digits = value >= 10 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits).replaceAll('.', ',')} ${units[unit]}';
}

/// « il y a 3 h », ou la date au-dela d'une semaine.
String formatAgo(DateTime? at, DateTime now) {
  if (at == null) return 'jamais';
  final d = now.difference(at);
  if (d.inMinutes < 1) return "à l'instant";
  if (d.inMinutes < 60) return 'il y a ${d.inMinutes} min';
  if (d.inHours < 24) return 'il y a ${d.inHours} h';
  if (d.inDays < 7) return 'il y a ${d.inDays} j';
  return 'le ${DateFormat('dd/MM/yyyy').format(at)}';
}

/// Charge des donnees, affiche l'attente ou l'erreur, et se recharge en
/// tirant vers le bas ou avec le bouton « Réessayer ».
class AdminLoader<T> extends StatefulWidget {
  const AdminLoader(
      {super.key, required this.load, required this.builder, this.footer});

  /// Affiche meme quand le chargement echoue.
  final Widget? footer;

  final Future<T> Function() load;
  final List<Widget> Function(
      BuildContext context, T data, Future<void> Function() reload) builder;

  @override
  State<AdminLoader<T>> createState() => _AdminLoaderState<T>();
}

class _AdminLoaderState<T> extends State<AdminLoader<T>>
    with AutomaticKeepAliveClientMixin {
  T? _data;
  String? _error;
  int _request = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    T? data;
    String? error;
    try {
      data = await widget.load();
    } on AdminException catch (e) {
      error = e.message;
    }
    // Une demande plus recente est partie entre-temps.
    if (!mounted || request != _request) return;
    setState(() {
      _error = error;
      if (error == null) _data = data;
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final data = _data;
    final error = _error;
    return RefreshIndicator(
      color: adminGreen,
      onRefresh: _load,
      child: LayoutBuilder(
        builder: (context, box) => ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          // Sur PC, une colonne lisible plutot que des lignes tres larges.
          padding: EdgeInsets.fromLTRB(
              max(16, (box.maxWidth - 860) / 2),
              16,
              max(16, (box.maxWidth - 860) / 2),
              MediaQuery.of(context).padding.bottom + 24),
          children: [
            if (error != null)
              AdminCard(
                child: Row(children: [
                  const Icon(Icons.error_outline, color: Colors.orangeAccent),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(error,
                          style: const TextStyle(color: Colors.white))),
                  TextButton(onPressed: _load, child: const Text('Réessayer')),
                ]),
              ),
            if (data == null && error == null)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child:
                    Center(child: CircularProgressIndicator(color: adminGreen)),
              ),
            if (data != null) ...widget.builder(context, data, _load),
            if (widget.footer != null) widget.footer!,
          ],
        ),
      ),
    );
  }
}

class AdminCard extends StatelessWidget {
  const AdminCard({super.key, this.title, this.trailing, required this.child});

  final String? title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
            color: _cardColor, borderRadius: BorderRadius.circular(12)),
        // Les ListTile des cartes ont besoin d'un Material pour leur encre.
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(children: [
                      Expanded(
                        child: Text(title!,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600)),
                      ),
                      if (trailing != null) trailing!,
                    ]),
                  ),
                child,
              ],
            ),
          ),
        ),
      );
}

/// Un chiffre cle, avec son evolution si la periode d'avant est mesuree.
class AdminStat extends StatelessWidget {
  const AdminStat(
      {super.key,
      required this.label,
      required this.value,
      this.now,
      this.before});

  final String label;
  final String value;
  final int? now;
  final int? before;

  @override
  Widget build(BuildContext context) {
    final before = this.before, now = this.now;
    String? change;
    if (before != null && now != null && before > 0) {
      final percent = ((now - before) * 100 / before).round();
      change = percent == 0
          ? 'stable'
          : '${percent > 0 ? '+' : '−'}${percent.abs()} % vs période d\'avant';
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: _cardColor, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(color: Colors.white70, fontSize: 13)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w700)),
          ),
          if (change != null)
            Text(change,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ],
      ),
    );
  }
}

/// Chiffres cles sur deux colonnes (telephone) ou quatre (PC).
class AdminStatGrid extends StatelessWidget {
  const AdminStatGrid({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: LayoutBuilder(builder: (context, box) {
          final columns = box.maxWidth >= 640 ? 4 : 2;
          final width = (box.maxWidth - 8 * (columns - 1)) / columns;
          return Wrap(spacing: 8, runSpacing: 8, children: [
            for (final child in children) SizedBox(width: width, child: child),
          ]);
        }),
      );
}

/// Histogramme d'une seule serie. Toucher (ou survoler) une barre affiche sa
/// valeur au-dessus du graphique ; au repos, c'est la plus haute.
class AdminBarChart extends StatefulWidget {
  const AdminBarChart({
    super.key,
    required this.values,
    required this.labelOf,
    required this.axisLabels,
  });

  final List<int> values;

  /// Texte complet d'une barre, par ex. « lundi 29/12 : 42 écoutes ».
  final String Function(int index) labelOf;

  /// Reperes sous l'axe, repartis du premier au dernier.
  final List<String> axisLabels;

  @override
  State<AdminBarChart> createState() => _AdminBarChartState();
}

class _AdminBarChartState extends State<AdminBarChart> {
  int? _selected;

  void _select(double x, double width) {
    final i = (x / width * widget.values.length)
        .floor()
        .clamp(0, widget.values.length - 1);
    if (i != _selected) setState(() => _selected = i);
  }

  @override
  void didUpdateWidget(AdminBarChart old) {
    super.didUpdateWidget(old);
    if (old.values.length != widget.values.length) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    final highest = values.reduce(max);
    final selected = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          selected != null
              ? widget.labelOf(selected)
              : highest == 0
                  ? 'Aucune écoute'
                  : 'Record : ${widget.labelOf(values.indexOf(highest))}',
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, box) => MouseRegion(
            onHover: (e) => _select(e.localPosition.dx, box.maxWidth),
            onExit: (_) => setState(() => _selected = null),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => _select(d.localPosition.dx, box.maxWidth),
              onHorizontalDragUpdate: (d) =>
                  _select(d.localPosition.dx, box.maxWidth),
              child: CustomPaint(
                size: Size(box.maxWidth, 120),
                painter: _BarsPainter(values, highest, selected),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final label in widget.axisLabels)
              Text(label,
                  style: const TextStyle(color: Colors.white54, fontSize: 11)),
          ],
        ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.highest, this.selected);

  final List<int> values;
  final int highest;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, size.height - 1, size.width, 1),
        Paint()..color = Colors.white24);
    if (highest == 0) return;
    final slot = size.width / values.length;
    final width = min(24.0, max(1.0, slot - 2));
    for (var i = 0; i < values.length; i++) {
      if (values[i] == 0) continue;
      final height = max(2.0, (size.height - 1) * values[i] / highest);
      final left = slot * i + (slot - width) / 2;
      final dimmed = selected != null && selected != i;
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(left, size.height - 1 - height, width, height),
          topLeft: Radius.circular(min(4, width / 2)),
          topRight: Radius.circular(min(4, width / 2)),
        ),
        Paint()..color = adminGreen.withValues(alpha: dimmed ? 0.4 : 1),
      );
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.values != values || old.selected != selected;
}

/// Choix de la periode : 7, 30 ou 90 jours.
class AdminPeriodChips extends StatelessWidget {
  const AdminPeriodChips(
      {super.key, required this.days, required this.onChanged});

  final int days;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(spacing: 8, children: [
          for (final choice in const [7, 30, 90])
            ChoiceChip(
              label: Text('$choice jours'),
              selected: days == choice,
              showCheckmark: false,
              selectedColor: adminGreen,
              labelStyle: TextStyle(
                  color: days == choice ? Colors.black : Colors.white),
              onSelected: (_) => onChanged(choice),
            ),
        ]),
      );
}

/// Ecoutes par jour. [showListeners] : pour toute la plateforme seulement.
class AdminDaysCard extends StatelessWidget {
  const AdminDaysCard(
      {super.key, required this.days, this.showListeners = false});

  final List<AdminDay> days;
  final bool showListeners;

  static const _weekdays = [
    'lun.',
    'mar.',
    'mer.',
    'jeu.',
    'ven.',
    'sam.',
    'dim.',
  ];

  String _label(AdminDay d) {
    final day = '${_weekdays[d.day.weekday - 1]} '
        '${DateFormat('dd/MM').format(d.day)} · ${formatPlays(d.plays)}';
    return showListeners
        ? '$day, ${d.listeners} auditeur${d.listeners > 1 ? 's' : ''}'
        : day;
  }

  @override
  Widget build(BuildContext context) {
    final short = DateFormat('dd/MM');
    return AdminCard(
      title: 'Écoutes par jour',
      child: AdminBarChart(
        values: [for (final d in days) d.plays],
        labelOf: (i) => _label(days[i]),
        axisLabels: [
          short.format(days.first.day),
          short.format(days[days.length ~/ 2].day),
          short.format(days.last.day),
        ],
      ),
    );
  }
}

/// Classement : nom, barre proportionnelle, nombre d'ecoutes.
class AdminRanking extends StatelessWidget {
  const AdminRanking({super.key, required this.items});

  final List<AdminRank> items;

  @override
  Widget build(BuildContext context) => Column(children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(text: item.name, children: [
                        if (item.subtitle?.isNotEmpty ?? false)
                          TextSpan(
                              text: '  ${item.subtitle}',
                              style: const TextStyle(color: Colors.white54)),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(formatCount(item.plays),
                      style: const TextStyle(color: Colors.white70)),
                ]),
                const SizedBox(height: 4),
                FractionallySizedBox(
                  widthFactor: item.plays / items.first.plays,
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                        color: adminGreen,
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ),
              ],
            ),
          ),
      ]);
}
