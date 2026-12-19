import 'package:material_ui/material_ui.dart';

/// Le schede della schermata Strumenti (dopo "Tutti").
enum ToolTab {
  read('Leggi'),
  create('Crea'),
  edit('Modifica'),
  convert('Converti'),
  other('Altro');

  const ToolTab(this.label);

  final String label;
}

/// Uno strumento della schermata Strumenti: icona, titolo e descrizione breve.
class ToolItem {
  const ToolItem({
    required this.id,
    required this.icon,
    required this.title,
    required this.description,
    required this.tab,
    required this.run,
  });

  final String id;
  final IconData icon;
  final String title;
  final String description;
  final ToolTab tab;
  final VoidCallback run;
}

/// La schermata Strumenti, in stile tesone: le schede in alto (Tutti, Leggi,
/// Crea, Modifica, Converti, Altro) e un elenco a una colonna con icona a sinistra,
/// titolo e sotto la descrizione. Gli strumenti sono le voci del menu, le stesse, senza
/// copie.
///
/// Si apre come schermata a parte (dalla voce Strumenti della barra in
/// basso). Toccare uno strumento la chiude e lo fa partire.
class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key, required this.items});

  final List<ToolItem> items;

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  /// Null e' "Tutti".
  ToolTab? _tab;

  /// Una chiave per ogni scheda, per tenere in vista quella scelta.
  final Map<ToolTab?, GlobalKey> _chipKeys = {};

  /// Passa alla scheda vicina: [step] 1 la successiva, -1 la precedente.
  void _moveTab(int step) {
    final tabs = <ToolTab?>[null, ...ToolTab.values];
    final next = tabs.indexOf(_tab) + step;
    if (next < 0 || next >= tabs.length) return;
    setState(() => _tab = tabs[next]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _chipKeys[tabs[next]]?.currentContext;
      if (context != null && context.mounted) {
        Scrollable.ensureVisible(context,
            alignment: 0.5, duration: const Duration(milliseconds: 150));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = [
      for (final i in widget.items)
        if (_tab == null || i.tab == _tab) i,
    ];
    return Scaffold(
      key: const ValueKey('tools-screen'),
      appBar: AppBar(title: const Text('Strumenti')),
      body: Column(
        children: [
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              children: [
                for (final (tab, label) in <(ToolTab?, String)>[
                  (null, 'Tutti'),
                  for (final t in ToolTab.values) (t, t.label),
                ])
                  Padding(
                    key: _chipKeys.putIfAbsent(tab, GlobalKey.new),
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: ValueKey('tools-tab-${tab?.name ?? 'all'}'),
                      label: Text(label),
                      selected: _tab == tab,
                      onSelected: (_) => setState(() => _tab = tab),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            // scorrere a destra o a sinistra cambia scheda
            child: GestureDetector(
              key: const ValueKey('tools-swipe'),
              behavior: HitTestBehavior.opaque,
              onHorizontalDragEnd: (details) {
                final v = details.primaryVelocity ?? 0;
                if (v < -300) _moveTab(1);
                if (v > 300) _moveTab(-1);
              },
              // cambiando scheda l'elenco si dissolve
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: KeyedSubtree(
                  key: ValueKey('tools-list-${_tab?.name ?? 'all'}'),
                  child: shown.isEmpty
                      ? Center(
                          child: Text(
                            'Nessuno strumento qui.',
                            key: const ValueKey('tools-empty'),
                            style: theme.textTheme.bodyMedium,
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          itemCount: shown.length,
                          itemBuilder: (context, index) {
                            final i = shown[index];
                            // una colonna a tutta larghezza: l'altezza segue
                            // titolo e descrizione
                            return Card(
                              key: ValueKey('tool-${i.id}'),
                              margin: const EdgeInsets.symmetric(vertical: 3),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () {
                                  Navigator.of(context).pop();
                                  i.run();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 10),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Icon(i.icon,
                                          size: 26,
                                          color: theme.colorScheme.primary),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(i.title,
                                                style: theme
                                                    .textTheme.titleMedium),
                                            if (i.description.isNotEmpty)
                                              Text(i.description,
                                                  style: theme
                                                      .textTheme.bodySmall),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
