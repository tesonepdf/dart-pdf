import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// Una voce del menu come la vede il compositore.
class MenuComposerItem {
  const MenuComposerItem({
    required this.id,
    required this.label,
    required this.toggle,
    this.isNew = false,
  });

  final String id;
  final String label;

  /// Si accende e si spegne.
  final bool toggle;

  /// Il file di disposizione non la nomina: e' una voce arrivata dopo l'ultimo
  /// salvataggio e sta dove la mette il codice.
  final bool isNew;
}

class MenuComposerBlock {
  MenuComposerBlock(this.title, this.items);

  /// null: il blocco senza titolo.
  final String? title;
  final List<MenuComposerItem> items;
}

class MenuComposerArea {
  MenuComposerArea(this.id, this.title, this.blocks,
      {this.custom = false, this.icon = ''});

  final String id;
  final String title;
  final List<MenuComposerBlock> blocks;

  /// Creata da chi compone il menu: nome e icona stanno nel file.
  final bool custom;

  /// La chiave dell'icona (`kMenuAreaIcons`); solo per le macroaree create.
  final String icon;
}

/// Le icone tra cui si sceglie per una macroarea nuova.
const Map<String, IconData> kMenuAreaIcons = {
  'folder': Icons.folder_outlined,
  'star': Icons.star_outline,
  'bookmark': Icons.bookmark_border,
  'heart': Icons.favorite_border,
  'bolt': Icons.bolt,
  'build': Icons.build_outlined,
  'edit': Icons.edit_outlined,
  'image': Icons.image_outlined,
  'document': Icons.description_outlined,
  'tune': Icons.tune,
  'share': Icons.share_outlined,
  'search': Icons.search,
  'lock': Icons.lock_outline,
  'cloud': Icons.cloud_outlined,
  'label': Icons.label_outline,
  'apps': Icons.apps,
};

/// Il file di disposizione (`MenuLayout.tryParse` lo legge) di queste macroaree.
String menuLayoutToJson(List<MenuComposerArea> areas,
        {DateTime? now, Iterable<String> deleted = const []}) =>
    const JsonEncoder.withIndent(' ').convert({
      'version': 1,
      'savedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      if (deleted.isNotEmpty) 'deleted': ([...deleted]..sort()),
      'areas': [
        for (final area in areas)
          {
            'id': area.id,
            if (area.custom) ...{
              'custom': true,
              'title': area.title,
              'icon': area.icon,
            },
            'blocks': [
              for (final block in area.blocks)
                {
                  'title': block.title,
                  'items': [for (final item in block.items) item.id],
                },
            ],
          },
      ],
    });

List<MenuComposerArea> _copy(List<MenuComposerArea> areas) => [
      for (final a in areas)
        MenuComposerArea(
            a.id,
            a.title,
            [
              for (final b in a.blocks)
                MenuComposerBlock(b.title, [...b.items]),
            ],
            custom: a.custom,
            icon: a.icon),
    ];

/// Esito di una sincronizzazione: il messaggio da mostrare e se la
/// disposizione di questo dispositivo e' cambiata.
typedef MenuSyncResult = ({String message, bool applied});

/// Le voci di adesso, per ricaricare la schermata dopo una sincronizzazione.
typedef MenuComposerCurrent = ({
  List<MenuComposerArea> areas,
  Set<String> deleted,
});

/// Apre la schermata in cui si spostano le voci del menu. [areas] sono le voci
/// di adesso (quelle vere, nuove comprese). [onSave] riceve il file di
/// disposizione, lo applica e lo salva, e torna il messaggio da mostrare.
/// [onReset] torna al menu dell'app.
Future<void> showMenuComposer(
  BuildContext context, {
  required List<MenuComposerArea> areas,
  required Future<String> Function(String json) onSave,
  required Future<void> Function() onReset,
  Set<String> deleted = const {},
  Future<MenuSyncResult> Function()? onSync,
  Future<MenuSyncResult> Function()? onConnect,
  Future<String> Function()? onStatus,
  Future<String?> Function()? onCheckRemoteNewer,
  MenuComposerCurrent Function()? current,
}) =>
    Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (context) => MenuComposerScreen(
        areas: areas,
        onSave: onSave,
        onReset: onReset,
        deleted: deleted,
        onSync: onSync,
        onConnect: onConnect,
        onStatus: onStatus,
        onCheckRemoteNewer: onCheckRemoteNewer,
        current: current,
      ),
    ));

class MenuComposerScreen extends StatefulWidget {
  const MenuComposerScreen({
    super.key,
    required this.areas,
    required this.onSave,
    required this.onReset,
    this.deleted = const {},
    this.onSync,
    this.onConnect,
    this.onStatus,
    this.onCheckRemoteNewer,
    this.current,
  });

  /// "Sincronizza ora": confronta col repo e prende la disposizione piu'
  /// recente. Senza, la riga di sincronizzazione non compare.
  final Future<MenuSyncResult> Function()? onSync;

  /// "Collega questo dispositivo": chiede il token e sincronizza.
  final Future<MenuSyncResult> Function()? onConnect;

  /// La riga di stato: collegato o no, e di quando e' la disposizione.
  final Future<String> Function()? onStatus;

  /// Prima di salvare: la frase che dice che il repo ha una disposizione piu'
  /// nuova, o null se non c'e'.
  final Future<String?> Function()? onCheckRemoteNewer;

  /// Le voci di adesso, per ricaricare dopo una sincronizzazione.
  final MenuComposerCurrent Function()? current;

  /// Le macroaree del codice gia' eliminate nel file di disposizione.
  final Set<String> deleted;
  final List<MenuComposerArea> areas;
  final Future<String> Function(String json) onSave;
  final Future<void> Function() onReset;

  @override
  State<MenuComposerScreen> createState() => _MenuComposerScreenState();
}

class _MenuComposerScreenState extends State<MenuComposerScreen> {
  late List<MenuComposerArea> _areas = _copy(widget.areas);
  late Set<String> _deleted = {...widget.deleted};
  final List<(List<MenuComposerArea>, Set<String>)> _history = [];
  final Set<String> _open = {};
  String? _selected;
  bool _dirty = false;
  bool _saving = false;
  bool _syncing = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final read = widget.onStatus;
    if (read == null) return;
    String text;
    try {
      text = await read();
    } catch (_) {
      text = '';
    }
    if (mounted) setState(() => _status = text);
  }

  /// Ricarica la schermata dalle voci di adesso (dopo aver preso la
  /// disposizione del repo): le modifiche non salvate si perdono.
  void _reloadFromApp() {
    final now = widget.current?.call();
    if (now == null) return;
    setState(() {
      _areas = _copy(now.areas);
      _deleted = {...now.deleted};
      _history.clear();
      _selected = null;
      _dirty = false;
    });
  }

  /// Esegue una sincronizzazione o un collegamento e mostra l'esito.
  Future<void> _runSync(Future<MenuSyncResult> Function() action,
      {bool confirmed = false}) async {
    if (_syncing) return;
    if (_dirty && !confirmed) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Ci sono modifiche non salvate'),
          content: const Text(
              'Se sul repo c\'e\' una disposizione piu\' nuova, prende il suo '
              'posto e le tue modifiche non salvate si perdono.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Annulla'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continua'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _syncing = true);
    MenuSyncResult result;
    try {
      result = await action();
    } catch (e) {
      result = (message: 'Sincronizzazione non riuscita: $e', applied: false);
    }
    if (!mounted) return;
    setState(() => _syncing = false);
    if (result.applied) _reloadFromApp();
    await _refreshStatus();
    if (mounted) _say(result.message);
  }

  // ---- posizione di una voce ----

  ({MenuComposerArea area, MenuComposerBlock block, int index})? _find(
      String id) {
    for (final area in _areas) {
      for (final block in area.blocks) {
        final index = block.items.indexWhere((i) => i.id == id);
        if (index >= 0) return (area: area, block: block, index: index);
      }
    }
    return null;
  }

  /// Tutti i blocchi in fila, per far scorrere una voce da un blocco al
  /// successivo anche tra macroaree.
  List<({MenuComposerArea area, MenuComposerBlock block})> _sequence() => [
        for (final area in _areas)
          for (final block in area.blocks) (area: area, block: block),
      ];

  void _remember() {
    _history.add((_copy(_areas), {..._deleted}));
    if (_history.length > 80) _history.removeAt(0);
  }

  void _change(VoidCallback edit) {
    setState(() {
      _remember();
      edit();
      _dirty = true;
    });
  }

  // ---- spostamenti ----

  void _moveStep(String id, int delta) {
    final at = _find(id);
    if (at == null) return;
    final blocks = _sequence();
    final pos = blocks.indexWhere((b) => identical(b.block, at.block));
    final item = at.block.items[at.index];
    if (delta < 0) {
      if (at.index > 0) {
        _change(() {
          at.block.items
            ..removeAt(at.index)
            ..insert(at.index - 1, item);
        });
      } else if (pos > 0) {
        _change(() {
          at.block.items.removeAt(at.index);
          blocks[pos - 1].block.items.add(item);
          _open.add(blocks[pos - 1].area.id);
        });
      }
    } else {
      if (at.index < at.block.items.length - 1) {
        _change(() {
          at.block.items
            ..removeAt(at.index)
            ..insert(at.index + 1, item);
        });
      } else if (pos < blocks.length - 1) {
        _change(() {
          at.block.items.removeAt(at.index);
          blocks[pos + 1].block.items.insert(0, item);
          _open.add(blocks[pos + 1].area.id);
        });
      }
    }
  }

  void _moveItemTo(String id, MenuComposerArea area, MenuComposerBlock block,
      {String? before}) {
    final at = _find(id);
    if (at == null || id == before) return;
    final item = at.block.items[at.index];
    _change(() {
      at.block.items.removeAt(at.index);
      final index =
          before == null ? -1 : block.items.indexWhere((i) => i.id == before);
      if (index < 0) {
        block.items.add(item);
      } else {
        block.items.insert(index, item);
      }
      _open.add(area.id);
      _selected = id;
    });
  }

  /// Mette [block] in [to], in cima o in fondo. Se la macroarea ha gia' un
  /// blocco con lo stesso nome, le voci si uniscono a quello.
  void _placeBlock(MenuComposerArea to, MenuComposerBlock block,
      {required bool atEnd}) {
    final same = to.blocks.indexWhere((b) => b.title == block.title);
    if (same >= 0) {
      to.blocks[same].items.addAll(block.items);
    } else if (atEnd) {
      to.blocks.add(block);
    } else {
      to.blocks.insert(0, block);
    }
    _open.add(to.id);
  }

  /// Se il blocco si puo' spostare di un posto: dentro la macroarea, oppure
  /// nella macroarea vicina quando e' il primo o l'ultimo.
  bool _canMoveBlock(MenuComposerArea area, int index, int delta) {
    final areaIndex = _areas.indexWhere((a) => identical(a, area));
    if (delta < 0) return index > 0 || areaIndex > 0;
    return index < area.blocks.length - 1 || areaIndex < _areas.length - 1;
  }

  void _moveBlock(MenuComposerArea area, int index, int delta) {
    final to = index + delta;
    if (to >= 0 && to < area.blocks.length) {
      _change(() {
        final block = area.blocks.removeAt(index);
        area.blocks.insert(to, block);
      });
      return;
    }
    // Il primo blocco sale in fondo alla macroarea di prima, l'ultimo scende
    // in cima a quella dopo.
    final areaIndex = _areas.indexWhere((a) => identical(a, area));
    final next = areaIndex + delta;
    if (areaIndex < 0 || next < 0 || next >= _areas.length) return;
    _change(() {
      final block = area.blocks.removeAt(index);
      _placeBlock(_areas[next], block, atEnd: delta < 0);
    });
  }

  void _moveBlockToArea(MenuComposerArea from, int index, MenuComposerArea to) {
    _change(() {
      _placeBlock(to, from.blocks.removeAt(index), atEnd: true);
    });
  }

  void _moveArea(int index, int delta) {
    final to = index + delta;
    if (to < 0 || to >= _areas.length) return;
    _change(() {
      final area = _areas.removeAt(index);
      _areas.insert(to, area);
    });
  }

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      final (areas, deleted) = _history.removeLast();
      _areas = areas;
      _deleted = deleted;
      _dirty = true;
      if (_selected != null && _find(_selected!) == null) _selected = null;
    });
  }

  // ---- aggiungere ed eliminare ----

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// Chiede un nome con una finestra; null se si annulla o resta vuoto.
  Future<String?> _askName(String title, String hint) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Annulla'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Aggiungi'),
          ),
        ],
      ),
    );
    final value = name?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  Future<void> _addArea() async {
    final controller = TextEditingController();
    var icon = kMenuAreaIcons.keys.first;
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Nuova macroarea'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const ValueKey('composer-new-area-name'),
                  controller: controller,
                  autofocus: true,
                  decoration: const InputDecoration(hintText: 'Nome'),
                ),
                const SizedBox(height: 14),
                const Text('Icona'),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final entry in kMenuAreaIcons.entries)
                    ChoiceChip(
                      key: ValueKey('composer-icon-${entry.key}'),
                      label: Icon(entry.value, size: 20),
                      selected: icon == entry.key,
                      onSelected: (_) => setLocal(() => icon = entry.key),
                    ),
                ]),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Annulla'),
            ),
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop((controller.text, icon)),
              child: const Text('Aggiungi'),
            ),
          ],
        ),
      ),
    );
    final name = result?.$1.trim();
    if (result == null || name == null || name.isEmpty) return;
    if (_areas.any((a) => a.title.toLowerCase() == name.toLowerCase())) {
      _say('C\'e\' gia\' una macroarea con questo nome.');
      return;
    }
    final id = 'x${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}';
    _change(() {
      _areas.add(MenuComposerArea(id, name, [MenuComposerBlock(null, [])],
          custom: true, icon: result.$2));
      _open.add(id);
    });
  }

  Future<void> _addBlock(MenuComposerArea area) async {
    final name = await _askName('Nuovo blocco in «${area.title}»', 'Nome');
    if (name == null) return;
    if (area.blocks
        .any((b) => (b.title ?? '').toLowerCase() == name.toLowerCase())) {
      _say('In questa macroarea c\'e\' gia\' un blocco con questo nome.');
      return;
    }
    _change(() {
      area.blocks.add(MenuComposerBlock(name, []));
      _open.add(area.id);
    });
  }

  void _deleteBlock(MenuComposerArea area, int index) {
    final block = area.blocks[index];
    if (block.items.isNotEmpty) {
      _say('Il blocco ha ancora ${block.items.length} voci: spostale prima '
          'in un altro blocco.');
      return;
    }
    _change(() => area.blocks.removeAt(index));
  }

  void _deleteArea(int index) {
    final area = _areas[index];
    if (area.id == 'other') {
      _say('«Altre voci» non si elimina: ci finiscono le funzioni senza posto.');
      return;
    }
    final total = area.blocks.fold<int>(0, (n, b) => n + b.items.length);
    if (total > 0) {
      _say('La macroarea ha ancora $total voci: spostale prima altrove.');
      return;
    }
    _change(() {
      _areas.removeAt(index);
      _open.remove(area.id);
      if (!area.custom) _deleted.add(area.id);
    });
  }

  // ---- finestre di scelta ----

  /// Se la voce si puo' spostare di un posto su ([delta] -1) o giu' (1): non
  /// la prima del menu verso l'alto, non l'ultima verso il basso.
  bool _canMove(String id, int delta) {
    final at = _find(id);
    if (at == null) return false;
    final blocks = _sequence();
    final pos = blocks.indexWhere((b) => identical(b.block, at.block));
    return delta < 0
        ? at.index > 0 || pos > 0
        : at.index < at.block.items.length - 1 || pos < blocks.length - 1;
  }

  Future<void> _chooseBlockForItem([String? itemId]) async {
    final id = itemId ?? _selected;
    final at = id == null ? null : _find(id);
    if (id == null || at == null) return;
    final choice = await showDialog<({MenuComposerArea a, MenuComposerBlock b})>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Sposta «${at.block.items[at.index].label}» in…'),
        children: [
          for (final area in _areas)
            if (area.blocks.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                child: Text(area.title,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
              for (final block in area.blocks)
                SimpleDialogOption(
                  onPressed: identical(block, at.block)
                      ? null
                      : () => Navigator.of(context).pop((a: area, b: block)),
                  child: Text(
                    '${block.title ?? 'Voci senza blocco'}  (${block.items.length})',
                  ),
                ),
            ],
        ],
      ),
    );
    if (choice != null) _moveItemTo(id, choice.a, choice.b);
  }

  Future<void> _chooseAreaForBlock(MenuComposerArea from, int index) async {
    final block = from.blocks[index];
    final to = await showDialog<MenuComposerArea>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Sposta il blocco «${block.title ?? 'Voci senza blocco'}» in…'),
        children: [
          for (final area in _areas)
            SimpleDialogOption(
              onPressed: identical(area, from)
                  ? null
                  : () => Navigator.of(context).pop(area),
              child: Text(area.title),
            ),
        ],
      ),
    );
    if (to != null) _moveBlockToArea(from, index, to);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    // Se sul repo c'e' una disposizione piu' nuova della tua, si avvisa prima
    // di sostituirla.
    final newer = await widget.onCheckRemoteNewer?.call();
    if (newer != null) {
      if (!mounted) return;
      final choice = await showDialog<int>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Il repo ha una versione piu\' nuova'),
          content: Text(newer),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(0),
              child: const Text('Annulla'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(1),
              child: const Text('Prendi quella del repo'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(2),
              child: const Text('Sostituisci con la mia'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (choice != 2) {
        setState(() => _saving = false);
        if (choice == 1) {
          final sync = widget.onSync;
          if (sync != null) await _runSync(sync, confirmed: true);
        }
        return;
      }
    }
    String message;
    try {
      message =
          await widget.onSave(menuLayoutToJson(_areas, deleted: _deleted));
      _dirty = false;
    } catch (e) {
      message = 'Salvataggio non riuscito: $e';
    }
    if (!mounted) return;
    setState(() => _saving = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Tornare al menu dell\'app?'),
        content: const Text(
            'Le tue modifiche al menu su questo dispositivo vengono tolte.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Annulla'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Torna al menu dell\'app'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.onReset();
    if (mounted) Navigator.of(context).pop();
  }

  // ---- disegno ----

  /// Un pulsante a icona stretto, per tre sulla stessa riga anche sul telefono.
  Widget _smallButton({
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) =>
      IconButton(
        key: key,
        tooltip: tooltip,
        icon: Icon(icon, size: 20),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 36, height: 36),
        onPressed: onPressed,
      );

  Widget _itemRow(MenuComposerArea area, MenuComposerBlock block,
      MenuComposerItem item) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected == item.id;
    final tile = Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      child: ListTile(
        dense: true,
        key: ValueKey('composer-item-${item.id}'),
        leading: const Icon(Icons.drag_indicator),
        title: Row(children: [
          Flexible(child: Text(item.label)),
          if (item.toggle) ...[
            const SizedBox(width: 6),
            Text('interruttore',
                style: TextStyle(fontSize: 11, color: scheme.tertiary)),
          ],
          if (item.isNew) ...[
            const SizedBox(width: 6),
            Text('nuova',
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: scheme.error)),
          ],
        ]),
        subtitle: Text(item.id,
            style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          _smallButton(
            key: ValueKey('composer-up-${item.id}'),
            tooltip: 'Sposta su la voce',
            icon: Icons.arrow_upward,
            onPressed:
                _canMove(item.id, -1) ? () => _moveStep(item.id, -1) : null,
          ),
          _smallButton(
            key: ValueKey('composer-down-${item.id}'),
            tooltip: 'Sposta giù la voce',
            icon: Icons.arrow_downward,
            onPressed:
                _canMove(item.id, 1) ? () => _moveStep(item.id, 1) : null,
          ),
          _smallButton(
            key: ValueKey('composer-move-${item.id}'),
            tooltip: 'Sposta la voce in un altro blocco',
            icon: Icons.swap_horiz,
            onPressed: () => _chooseBlockForItem(item.id),
          ),
        ]),
        onTap: () => setState(() => _selected = selected ? null : item.id),
      ),
    );
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => details.data != item.id,
      onAcceptWithDetails: (details) =>
          _moveItemTo(details.data, area, block, before: item.id),
      builder: (context, candidates, _) => Column(children: [
        if (candidates.isNotEmpty)
          Container(height: 3, color: scheme.primary),
        LongPressDraggable<String>(
          data: item.id,
          feedback: Material(
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Text(item.label),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: tile),
          child: tile,
        ),
      ]),
    );
  }

  Widget _blockView(MenuComposerArea area, int index) {
    final block = area.blocks[index];
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        color: scheme.surfaceContainerHighest,
        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        child: Row(children: [
          Expanded(
            child: Text(block.title ?? 'Voci senza blocco',
                style: TextStyle(
                    fontWeight: FontWeight.w700, color: scheme.primary)),
          ),
          Text('${block.items.length}'),
          IconButton(
            key: ValueKey('composer-block-up-${area.id}-$index'),
            tooltip: 'Sposta su il blocco (il primo sale nella macroarea prima)',
            icon: const Icon(Icons.arrow_upward, size: 20),
            onPressed: _canMoveBlock(area, index, -1)
                ? () => _moveBlock(area, index, -1)
                : null,
          ),
          IconButton(
            key: ValueKey('composer-block-down-${area.id}-$index'),
            tooltip: 'Sposta giù il blocco (l\'ultimo scende nella macroarea dopo)',
            icon: const Icon(Icons.arrow_downward, size: 20),
            onPressed: _canMoveBlock(area, index, 1)
                ? () => _moveBlock(area, index, 1)
                : null,
          ),
          IconButton(
            tooltip: 'Sposta il blocco in un\'altra macroarea',
            icon: const Icon(Icons.swap_horiz, size: 22),
            onPressed: () => _chooseAreaForBlock(area, index),
          ),
          IconButton(
            key: ValueKey('composer-delete-block-${area.id}-$index'),
            tooltip: 'Elimina il blocco (solo se vuoto)',
            icon: const Icon(Icons.delete_outline, size: 22),
            onPressed: () => _deleteBlock(area, index),
          ),
        ]),
      ),
      if (block.items.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(14, 8, 14, 0),
          child: Text('Vuoto: trascina qui una voce, oppure toccala e '
              'scegli «Sposta in…».'),
        ),
      for (final item in block.items) _itemRow(area, block, item),
      // sul fondo del blocco si lascia cadere una voce per metterla in coda
      DragTarget<String>(
        onWillAcceptWithDetails: (_) => true,
        onAcceptWithDetails: (details) =>
            _moveItemTo(details.data, area, block),
        builder: (context, candidates, _) => Container(
          height: candidates.isEmpty ? 10 : 28,
          color: candidates.isEmpty
              ? Colors.transparent
              : scheme.primary.withValues(alpha: 0.18),
        ),
      ),
    ]);
  }

  Widget _areaView(int index) {
    final area = _areas[index];
    final scheme = Theme.of(context).colorScheme;
    final open = _open.contains(area.id);
    final total = area.blocks.fold<int>(0, (n, b) => n + b.items.length);
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Material(
          color: scheme.primary,
          child: InkWell(
            onTap: () => setState(() {
              if (!_open.remove(area.id)) _open.add(area.id);
            }),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
              child: Row(children: [
                Icon(open ? Icons.expand_more : Icons.chevron_right,
                    color: scheme.onPrimary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(area.title,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: scheme.onPrimary)),
                ),
                Text('$total', style: TextStyle(color: scheme.onPrimary)),
                IconButton(
                  tooltip: 'Sposta su la macroarea',
                  icon: Icon(Icons.arrow_upward,
                      size: 20, color: scheme.onPrimary),
                  onPressed: index == 0 ? null : () => _moveArea(index, -1),
                ),
                IconButton(
                  tooltip: 'Sposta giù la macroarea',
                  icon: Icon(Icons.arrow_downward,
                      size: 20, color: scheme.onPrimary),
                  onPressed: index == _areas.length - 1
                      ? null
                      : () => _moveArea(index, 1),
                ),
                if (area.id != 'other')
                  IconButton(
                    key: ValueKey('composer-delete-area-${area.id}'),
                    tooltip: 'Elimina la macroarea (solo se vuota)',
                    icon: Icon(Icons.delete_outline,
                        size: 20, color: scheme.onPrimary),
                    onPressed: () => _deleteArea(index),
                  ),
              ]),
            ),
          ),
        ),
        if (open && area.blocks.isEmpty)
          const Padding(
            padding: EdgeInsets.all(14),
            child: Text('Nessun blocco: puoi spostare qui un blocco di un\'altra macroarea.'),
          ),
        if (open)
          for (var i = 0; i < area.blocks.length; i++) _blockView(area, i),
        if (open)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: ValueKey('composer-add-block-${area.id}'),
              onPressed: () => _addBlock(area),
              icon: const Icon(Icons.add),
              label: const Text('Aggiungi blocco'),
            ),
          ),
      ]),
    );
  }

  /// Lo stato della sincronizzazione tra dispositivi e i due pulsanti.
  Widget _syncCard() {
    return Card(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            _status.isEmpty ? 'Menu uguale su tutti i dispositivi' : _status,
            key: const ValueKey('composer-sync-status'),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (widget.onSync != null)
              FilledButton.tonalIcon(
                key: const ValueKey('composer-sync-now'),
                onPressed:
                    _syncing ? null : () => _runSync(widget.onSync!),
                icon: const Icon(Icons.sync),
                label: Text(_syncing ? 'Sincronizzo…' : 'Sincronizza ora'),
              ),
            if (widget.onConnect != null)
              OutlinedButton.icon(
                key: const ValueKey('composer-connect'),
                onPressed:
                    _syncing ? null : () => _runSync(widget.onConnect!),
                icon: const Icon(Icons.link),
                label: const Text('Collega questo dispositivo'),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget? _selectionBar() {
    final id = _selected;
    final at = id == null ? null : _find(id);
    if (id == null || at == null) return null;
    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              '${at.block.items[at.index].label}  —  ${at.area.title} › ${at.block.title ?? 'senza blocco'}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              OutlinedButton.icon(
                onPressed: () => _moveStep(id, -1),
                icon: const Icon(Icons.arrow_upward),
                label: const Text('Su'),
              ),
              OutlinedButton.icon(
                onPressed: () => _moveStep(id, 1),
                icon: const Icon(Icons.arrow_downward),
                label: const Text('Giù'),
              ),
              FilledButton.icon(
                onPressed: _chooseBlockForItem,
                icon: const Icon(Icons.drive_file_move_outlined),
                label: const Text('Sposta in…'),
              ),
              TextButton(
                onPressed: () => setState(() => _selected = null),
                child: const Text('Chiudi'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_dirty ? 'Componi il menu (non salvato)' : 'Componi il menu'),
        actions: [
          IconButton(
            tooltip: 'Annulla l\'ultima modifica',
            icon: const Icon(Icons.undo),
            onPressed: _history.isEmpty ? null : _undo,
          ),
          IconButton(
            tooltip: 'Torna al menu dell\'app',
            icon: const Icon(Icons.restore),
            onPressed: _reset,
          ),
          TextButton(
            key: const ValueKey('composer-save'),
            onPressed: _saving ? null : _save,
            child: const Text('Salva'),
          ),
        ],
      ),
      bottomNavigationBar: _selectionBar(),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Text(
              'Ogni voce ha le frecce Su e Giù e il tasto per spostarla in un '
              'altro blocco. Oppure tienila premuta e trascinala su un\'altra voce. '
              'Le frecce dei blocchi e delle macroaree spostano anche quelli: '
              'il primo blocco sale nella macroarea prima, l\'ultimo scende '
              'in quella dopo. '
              'Il cestino elimina un blocco o una macroarea solo se sono vuoti. '
              'Le voci "nuove" sono arrivate dopo l\'ultimo salvataggio.',
            ),
          ),
          if (widget.onSync != null || widget.onConnect != null)
            _syncCard(),
          for (var i = 0; i < _areas.length; i++) _areaView(i),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: FilledButton.tonalIcon(
              key: const ValueKey('composer-add-area'),
              onPressed: _addArea,
              icon: const Icon(Icons.add),
              label: const Text('Aggiungi macroarea'),
            ),
          ),
        ],
      ),
    );
  }
}
