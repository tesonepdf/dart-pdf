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
  MenuComposerArea(this.id, this.title, this.blocks);

  final String id;
  final String title;
  final List<MenuComposerBlock> blocks;
}

/// Il file di disposizione (`MenuLayout.tryParse` lo legge) di queste macroaree.
String menuLayoutToJson(List<MenuComposerArea> areas, {DateTime? now}) =>
    const JsonEncoder.withIndent(' ').convert({
      'version': 1,
      'savedAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'areas': [
        for (final area in areas)
          {
            'id': area.id,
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
        MenuComposerArea(a.id, a.title, [
          for (final b in a.blocks) MenuComposerBlock(b.title, [...b.items]),
        ]),
    ];

/// Apre la schermata in cui si spostano le voci del menu. [areas] sono le voci
/// di adesso (quelle vere, nuove comprese). [onSave] riceve il file di
/// disposizione, lo applica e lo salva, e torna il messaggio da mostrare.
/// [onReset] torna al menu dell'app.
Future<void> showMenuComposer(
  BuildContext context, {
  required List<MenuComposerArea> areas,
  required Future<String> Function(String json) onSave,
  required Future<void> Function() onReset,
}) =>
    Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (context) =>
          MenuComposerScreen(areas: areas, onSave: onSave, onReset: onReset),
    ));

class MenuComposerScreen extends StatefulWidget {
  const MenuComposerScreen({
    super.key,
    required this.areas,
    required this.onSave,
    required this.onReset,
  });

  final List<MenuComposerArea> areas;
  final Future<String> Function(String json) onSave;
  final Future<void> Function() onReset;

  @override
  State<MenuComposerScreen> createState() => _MenuComposerScreenState();
}

class _MenuComposerScreenState extends State<MenuComposerScreen> {
  late List<MenuComposerArea> _areas = _copy(widget.areas);
  final List<List<MenuComposerArea>> _history = [];
  final Set<String> _open = {};
  String? _selected;
  bool _dirty = false;
  bool _saving = false;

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
    _history.add(_copy(_areas));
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

  void _moveBlock(MenuComposerArea area, int index, int delta) {
    final to = index + delta;
    if (to < 0 || to >= area.blocks.length) return;
    _change(() {
      final block = area.blocks.removeAt(index);
      area.blocks.insert(to, block);
    });
  }

  void _moveBlockToArea(MenuComposerArea from, int index, MenuComposerArea to) {
    _change(() {
      to.blocks.add(from.blocks.removeAt(index));
      _open.add(to.id);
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
      _areas = _history.removeLast();
      _dirty = true;
      if (_selected != null && _find(_selected!) == null) _selected = null;
    });
  }

  // ---- finestre di scelta ----

  Future<void> _chooseBlockForItem() async {
    final id = _selected;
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
    String message;
    try {
      message = await widget.onSave(menuLayoutToJson(_areas));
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
            tooltip: 'Sposta su il blocco',
            icon: const Icon(Icons.arrow_upward, size: 20),
            onPressed: index == 0 ? null : () => _moveBlock(area, index, -1),
          ),
          IconButton(
            tooltip: 'Sposta giù il blocco',
            icon: const Icon(Icons.arrow_downward, size: 20),
            onPressed: index == area.blocks.length - 1
                ? null
                : () => _moveBlock(area, index, 1),
          ),
          IconButton(
            tooltip: 'Sposta il blocco in un\'altra macroarea',
            icon: const Icon(Icons.swap_horiz, size: 22),
            onPressed: () => _chooseAreaForBlock(area, index),
          ),
        ]),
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
      ]),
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
              'Tocca una voce per sceglierla: in basso compaiono Su, Giù e '
              'Sposta in…. Oppure tienila premuta e trascinala su un\'altra voce. '
              'Le frecce dei blocchi e delle macroaree spostano anche quelli. '
              'Le voci "nuove" sono arrivate dopo l\'ultimo salvataggio.',
            ),
          ),
          for (var i = 0; i < _areas.length; i++) _areaView(i),
        ],
      ),
    );
  }
}
