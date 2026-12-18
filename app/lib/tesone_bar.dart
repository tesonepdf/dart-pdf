import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Una scelta del piccolo menu di un pulsante (si apre con il tap lungo).
class TesoneChoice {
  const TesoneChoice({
    required this.id,
    required this.icon,
    required this.label,
    required this.run,
    this.choices = const [],
  });

  final String id;
  final IconData icon;
  final String label;
  final VoidCallback run;

  /// Se non e' vuoto, toccando la voce si apre questo secondo menu al posto
  /// di [run].
  final List<TesoneChoice> choices;
}

/// Un pulsante della barra strumenti in basso, in stile tesone: icona e nome.
/// Un tap accende o spegne lo strumento; se ha [choices], il tap lungo apre il
/// menu con gli altri strumenti del gruppo.
class TesoneBarItem {
  const TesoneBarItem({
    required this.id,
    required this.icon,
    required this.label,
    required this.run,
    this.choices = const [],
    this.selected = false,
    this.enabled = true,
  });

  final String id;
  final IconData icon;
  final String label;
  final VoidCallback run;
  final List<TesoneChoice> choices;
  final bool selected;
  final bool enabled;
}

/// Lo strumento scelto con il tap lungo su ogni pulsante della barra
/// (Commento, Evidenzia, Disegna, Compila e firma), salvato sul dispositivo:
/// il tap normale avvia sempre quello. Un'unica istanza serve tutte le
/// finestre.
class TesoneBarChoices extends ChangeNotifier {
  TesoneBarChoices();

  static final TesoneBarChoices instance = TesoneBarChoices();

  static const _prefix = 'dart_pdf_editor_app.bar_choice.';

  final Map<String, String> _chosen = {};
  Future<void>? _loading;

  /// L'id dello strumento scelto per il pulsante [item], o null.
  String? of(String item) => _chosen[item];

  /// Tutte le scelte in un testo solo: cambia quando cambia una scelta.
  String get snapshot {
    final keys = _chosen.keys.toList()..sort();
    return [for (final k in keys) '$k=${_chosen[k]}'].join(';');
  }

  /// Legge le scelte salvate. Si puo' chiamare piu' volte.
  Future<void> load() => _loading ??= _read();

  Future<void> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      var changed = false;
      for (final k in prefs.getKeys()) {
        if (!k.startsWith(_prefix)) continue;
        final id = k.substring(_prefix.length);
        // una scelta fatta mentre si leggeva vince su quella salvata
        if (_chosen.containsKey(id)) continue;
        final v = prefs.getString(k);
        if (v == null) continue;
        _chosen[id] = v;
        changed = true;
      }
      if (changed) notifyListeners();
    } catch (error) {
      debugPrint('Bar choices unreadable: $error');
    }
  }

  /// Ricorda che il pulsante [item] usa lo strumento [choice].
  Future<void> save(String item, String choice) async {
    if (_chosen[item] == choice) return;
    _chosen[item] = choice;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('$_prefix$item', choice);
    } catch (error) {
      debugPrint('Bar choice not saved: $error');
    }
  }
}

/// Ridisegna quando [read] cambia valore: la barra deve seguire lo strumento
/// attivo, senza rifarsi a ogni altra modifica di [source].
class RebuildOnChange extends StatefulWidget {
  const RebuildOnChange({
    super.key,
    required this.source,
    required this.read,
    required this.builder,
  });

  final Listenable source;
  final Object Function() read;
  final WidgetBuilder builder;

  @override
  State<RebuildOnChange> createState() => _RebuildOnChangeState();
}

class _RebuildOnChangeState extends State<RebuildOnChange> {
  late Object _value = widget.read();

  @override
  void initState() {
    super.initState();
    widget.source.addListener(_check);
  }

  @override
  void didUpdateWidget(RebuildOnChange old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      old.source.removeListener(_check);
      widget.source.addListener(_check);
    }
    _value = widget.read();
  }

  @override
  void dispose() {
    widget.source.removeListener(_check);
    super.dispose();
  }

  void _check() {
    final value = widget.read();
    if (value != _value) setState(() => _value = value);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// La barra strumenti del documento, in stile tesone: sei pulsanti con icona
/// e nome, sotto la pagina.
class TesoneToolbar extends StatelessWidget {
  const TesoneToolbar({super.key, required this.items});

  final List<TesoneBarItem> items;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: const ValueKey('tesone-toolbar'),
      color: theme.colorScheme.surface,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 76,
          child: Row(
            children: [
              for (final item in items)
                Expanded(child: _TesoneBarButton(item: item)),
            ],
          ),
        ),
      ),
    );
  }
}

class _TesoneBarButton extends StatelessWidget {
  const _TesoneBarButton({required this.item});

  final TesoneBarItem item;

  Future<void> _openMenu(
      BuildContext context, List<TesoneChoice> choices) async {
    final box = context.findRenderObject();
    if (box is! RenderBox || choices.isEmpty) return;
    final topLeft = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.sizeOf(context);
    final above = topLeft.dy - 8;
    final picked = await showMenu<int>(
      context: context,
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        above - 48.0 * choices.length,
        screen.width - topLeft.dx - box.size.width,
        screen.height - above,
      ),
      items: [
        for (final (i, c) in choices.indexed)
          PopupMenuItem<int>(
            key: ValueKey('tesone-choice-${c.id}'),
            value: i,
            child: Row(
              children: [
                Icon(c.icon, size: 22),
                const SizedBox(width: 12),
                Flexible(child: Text(c.label)),
              ],
            ),
          ),
      ],
    );
    if (picked == null) return;
    final choice = choices[picked];
    if (choice.choices.isEmpty) {
      // lo strumento parte a menu chiuso: se partisse durante la chiusura il
      // menu resterebbe sopra il pulsante finche' la schermata si ridisegna
      await Future<void>.delayed(const Duration(milliseconds: 250));
      choice.run();
    } else if (context.mounted) {
      await _openMenu(context, choice.choices);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = item.enabled
        ? theme.colorScheme.onSurface
        : theme.colorScheme.onSurface.withValues(alpha: 0.38);
    // acceso: fondo pieno, icona chiara e nome in grassetto
    final on = item.selected && item.enabled;
    final iconColor = on ? theme.colorScheme.onPrimary : color;
    return InkWell(
      key: ValueKey('tesone-bar-${item.id}'),
      onTap: item.enabled ? item.run : null,
      onLongPress:
          item.choices.isEmpty
              ? null
              : () => unawaited(_openMenu(context, item.choices)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 48,
              height: 36,
              decoration: BoxDecoration(
                color: on ? theme.colorScheme.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(item.icon, size: 26, color: iconColor),
                ],
              ),
            ),
            const SizedBox(height: 3),
            Text(
              item.label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: on ? theme.colorScheme.primary : color,
                fontWeight: on ? FontWeight.bold : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Uno strumento della finestra "Altri strumenti".
class MoreToolTile {
  const MoreToolTile({
    required this.id,
    required this.icon,
    required this.label,
    required this.run,
  });

  final String id;
  final IconData icon;
  final String label;
  final VoidCallback run;
}

/// Un blocco di strumenti, con un titolo se non e' il primo.
class MoreToolsSection {
  const MoreToolsSection({this.title, required this.tiles});

  final String? title;
  final List<MoreToolTile> tiles;
}

/// La finestra "Altri strumenti", in stile tesone: una griglia a 4 colonne di
/// riquadri colorati con icona e nome. Toccarne uno la chiude e lo fa partire.
Future<void> showMoreToolsSheet(
  BuildContext context, {
  required String title,
  required List<MoreToolsSection> sections,
}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => _MoreToolsSheet(title: title, sections: sections),
    );

class _MoreToolsSheet extends StatelessWidget {
  const _MoreToolsSheet({required this.title, required this.sections});

  final String title;
  final List<MoreToolsSection> sections;

  static const _palette = <Color>[
    Colors.pink,
    Colors.teal,
    Colors.indigo,
    Colors.cyan,
    Colors.green,
    Colors.blue,
    Colors.red,
    Colors.orange,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var n = 0;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: SingleChildScrollView(
          key: const ValueKey('more-tools-sheet'),
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              for (final section in sections) ...[
                if (section.title != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: Text(section.title!,
                        style: theme.textTheme.titleSmall),
                  ),
                GridView.count(
                  crossAxisCount: 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.74,
                  children: [
                    for (final t in section.tiles)
                      Builder(builder: (context) {
                        final base = _palette[n++ % _palette.length];
                        return InkWell(
                          key: ValueKey('more-tool-${t.id}'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            Navigator.of(context).pop();
                            t.run();
                          },
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: base.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(t.icon, size: 30, color: base),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                t.label,
                                maxLines: 3,
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium,
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
