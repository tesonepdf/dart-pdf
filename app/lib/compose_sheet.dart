import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dart_pdf_editor/dart_pdf_editor.dart' show PdfPageExport;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pdf_document/pdf_document.dart';

import 'file_io.dart';
import 'l10n/app_l10n.dart';
import 'strip_remove.dart' show rotateStripSelection, stripThicknessPt;

/// Margine e spazio tra i ritagli sul foglio, in punti (1 pt = 1/72 pollice).
const double kSheetMargin = 20;
const double kSheetGap = 10;

/// Una parte di una pagina di un PDF, scelta per essere messa su un foglio.
class SheetCrop {
  SheetCrop({
    required this.name,
    required this.source,
    required this.page,
    required this.region,
    required this.rotation,
    required this.sourceBytes,
    required this.pageSize,
    required this.fraction,
    this.preview,
  });

  /// Nome del PDF di provenienza.
  final String name;
  final PdfDocument source;

  /// I byte del PDF di provenienza (servono per salvare la composizione).
  final Uint8List sourceBytes;

  /// Immagine della pagina intera, per la miniatura (può mancare).
  final Uint8List? preview;

  /// Misura della pagina come si vede, in punti.
  final ({double width, double height}) pageSize;

  /// La parte scelta in frazioni della pagina vista (0..1, in alto a sinistra).
  final Rect fraction;

  /// Pagina di provenienza, da 0.
  final int page;

  /// La parte scelta, nello spazio della pagina prima della rotazione.
  final PdfRect region;

  /// Rotazione con cui la pagina si vede (0, 90, 180, 270).
  final int rotation;

  ({double width, double height}) get size =>
      pdfRegionDisplaySize(region, rotation);

  String get description {
    String mm(double pt) => (pt * 25.4 / 72).round().toString();
    return 'pag. ${page + 1} · ${mm(size.width)}×${mm(size.height)} mm';
  }
}

/// Dove va un ritaglio: foglio (da 0), angolo in basso a sinistra, scala.
class SheetPlacement {
  const SheetPlacement(this.sheet, this.x, this.y, this.scale,
      [this.turns = 0]);
  final int sheet;
  final double x;
  final double y;
  final double scale;

  /// Quarti di giro in senso orario dati al ritaglio (0-3).
  final int turns;
}

/// Mette i ritagli sui fogli, nell'ordine dato: file dopo file, dall'alto a
/// sinistra, affiancati finché ci stanno, poi una nuova riga, poi un nuovo
/// foglio. Misura vera; solo un ritaglio più grande del foglio si rimpicciolisce.
List<SheetPlacement> layoutSheetCrops(
  List<({double width, double height})> sizes, {
  double pageWidth = 595.28,
  double pageHeight = 841.89,
}) {
  final availW = pageWidth - 2 * kSheetMargin;
  final availH = pageHeight - 2 * kSheetMargin;
  final out = <SheetPlacement>[];
  var sheet = 0;
  var x = kSheetMargin;
  var rowTop = pageHeight - kSheetMargin;
  var rowHeight = 0.0;
  for (final size in sizes) {
    final scale = math.min(
        1.0, math.min(availW / size.width, availH / size.height));
    final w = size.width * scale;
    final h = size.height * scale;
    if (x > kSheetMargin && x + w > pageWidth - kSheetMargin + 0.01) {
      // non ci sta più in questa riga
      rowTop -= rowHeight + kSheetGap;
      x = kSheetMargin;
      rowHeight = 0;
    }
    // 0,01 punti di tolleranza: un ritaglio alto quanto l'area utile non deve
    // far passare al foglio dopo per un errore di arrotondamento.
    if (rowTop - h < kSheetMargin - 0.01) {
      sheet++;
      x = kSheetMargin;
      rowTop = pageHeight - kSheetMargin;
      rowHeight = 0;
    }
    out.add(SheetPlacement(sheet, x, rowTop - h, scale));
    x += w + kSheetGap;
    rowHeight = math.max(rowHeight, h);
  }
  return out;
}

/// Crea il PDF con tutti i ritagli sui fogli A4.
Uint8List composeSheets(List<SheetCrop> crops,
    {List<SheetPlacement>? placements}) {
  placements ??= layoutSheetCrops([for (final c in crops) c.size]);
  final sheets = placements.fold<int>(1, (m, p) => math.max(m, p.sheet + 1));
  final doc = PdfDocument.open(
      PdfBlankDocument.create(pageSize: PdfPageSize.a4, pageCount: sheets));
  final editor = PdfEditor(doc);
  final imports = PdfSheetImports();
  for (var i = 0; i < crops.length; i++) {
    final c = crops[i];
    final p = placements[i];
    editor.placePageRegion(
      imports,
      sheet: p.sheet,
      source: c.source,
      sourcePage: c.page,
      region: c.region,
      x: p.x,
      y: p.y,
      scale: p.scale,
      turns: p.turns,
    );
  }
  return editor.save();
}

/// Dal rettangolo disegnato sull'immagine della pagina (frazioni 0..1, origine
/// in alto a sinistra) alla parte di pagina, nello spazio della pagina prima
/// della rotazione.
PdfRect regionFromSelection(Rect sel, PdfRect box, int rotation) {
  (double, double) toPage(double fx, double fy) => switch (rotation) {
        90 => (fy, fx),
        180 => (1 - fx, fy),
        270 => (1 - fy, 1 - fx),
        _ => (fx, 1 - fy),
      };
  final (u1, v1) = toPage(sel.left, sel.top);
  final (u2, v2) = toPage(sel.right, sel.bottom);
  return PdfRect.normalized(
    box.left + u1 * box.width,
    box.bottom + v1 * box.height,
    box.left + u2 * box.width,
    box.bottom + v2 * box.height,
  );
}

/// Disegna una pagina per l'anteprima e le miniature.
Future<Uint8List> renderPagePreview(PdfPage page) {
  final size = pdfRegionDisplaySize(page.cropBox, page.rotation);
  final scale = 1600 / math.max(size.width, size.height);
  return PdfPageExport.exportPage(page, scale: scale);
}

/// La composizione (PDF di partenza, ritagli e posizioni) come file di testo.
Uint8List encodeComposition(
    List<SheetCrop> crops, List<SheetPlacement>? placements) {
  final sources = <SheetCrop>[];
  int indexOf(SheetCrop c) {
    final i = sources.indexWhere((o) => identical(o.sourceBytes, c.sourceBytes));
    if (i >= 0) return i;
    sources.add(c);
    return sources.length - 1;
  }

  final cropList = <Map<String, Object>>[];
  for (final c in crops) {
    cropList.add({
      'source': indexOf(c),
      'page': c.page,
      'region': [c.region.left, c.region.bottom, c.region.right, c.region.top],
      'rotation': c.rotation,
      'fraction': [
        c.fraction.left,
        c.fraction.top,
        c.fraction.right,
        c.fraction.bottom,
      ],
    });
  }
  final map = <String, Object>{
    'version': 1,
    'sources': [
      for (final c in sources)
        {'name': c.name, 'data': base64Encode(c.sourceBytes)},
    ],
    'crops': cropList,
    if (placements != null)
      'placements': [
        for (final p in placements) [p.sheet, p.x, p.y, p.scale, p.turns],
      ],
  };
  return Uint8List.fromList(utf8.encode(jsonEncode(map)));
}

/// Il contrario di [encodeComposition].
Future<({List<SheetCrop> crops, List<SheetPlacement>? placements})>
    decodeComposition(Uint8List data) async {
  final map = jsonDecode(utf8.decode(data)) as Map<String, dynamic>;
  final names = <String>[];
  final byteList = <Uint8List>[];
  final docs = <PdfDocument>[];
  for (final item in map['sources'] as List<dynamic>) {
    final m = item as Map<String, dynamic>;
    final bytes = base64Decode(m['data'] as String);
    names.add(m['name'] as String);
    byteList.add(bytes);
    docs.add(PdfDocument.open(bytes));
  }
  final previews = <String, Uint8List>{};
  final crops = <SheetCrop>[];
  for (final item in map['crops'] as List<dynamic>) {
    final m = item as Map<String, dynamic>;
    final si = m['source'] as int;
    final pageIndex = m['page'] as int;
    final page = docs[si].page(pageIndex);
    final key = '$si:$pageIndex';
    Uint8List? preview = previews[key];
    if (preview == null) {
      try {
        preview = await renderPagePreview(page);
        previews[key] = preview;
      } catch (_) {
        preview = null;
      }
    }
    final r = (m['region'] as List<dynamic>).map((v) => (v as num).toDouble());
    final rr = r.toList();
    final f = (m['fraction'] as List<dynamic>)
        .map((v) => (v as num).toDouble())
        .toList();
    crops.add(SheetCrop(
      name: names[si],
      source: docs[si],
      page: pageIndex,
      region: PdfRect(rr[0], rr[1], rr[2], rr[3]),
      rotation: m['rotation'] as int,
      sourceBytes: byteList[si],
      pageSize: pdfRegionDisplaySize(page.cropBox, page.rotation),
      fraction: Rect.fromLTRB(f[0], f[1], f[2], f[3]),
      preview: preview,
    ));
  }
  List<SheetPlacement>? placements;
  final rawPlacements = map['placements'];
  if (rawPlacements is List<dynamic>) {
    placements = [
      for (final item in rawPlacements)
        if (item is List<dynamic>)
          SheetPlacement(
            (item[0] as num).toInt(),
            (item[1] as num).toDouble(),
            (item[2] as num).toDouble(),
            (item[3] as num).toDouble(),
            item.length > 4 ? (item[4] as num).toInt() : 0,
          ),
    ];
  }
  return (crops: crops, placements: placements);
}

/// Salva la composizione in un file: si condivide sul telefono, finestra di
/// salvataggio sul computer, scaricamento sul web.
Future<void> saveComposition(BuildContext context, List<SheetCrop> crops,
    List<SheetPlacement>? placements) async {
  const name = 'composizione.json';
  final file = XFile.fromData(encodeComposition(crops, placements),
      mimeType: 'application/json', name: name);
  if (kIsWeb) {
    await file.saveTo(name);
    return;
  }
  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        title: name,
        sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
      ));
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [_compositionTypeGroup],
      );
      if (location != null) await file.saveTo(location.path);
  }
}

XTypeGroup get _compositionTypeGroup => XTypeGroup(
      label: 'Composizione',
      extensions: const ['json'],
      mimeTypes: const ['application/json'],
      uniformTypeIdentifiers: const ['public.json'],
    );

/// Miniatura della parte scelta.
class _CropThumbnail extends StatelessWidget {
  const _CropThumbnail(this.crop);

  final SheetCrop crop;

  @override
  Widget build(BuildContext context) {
    final png = crop.preview;
    if (png == null) {
      return const SizedBox(width: 56, height: 56, child: Icon(Icons.crop));
    }
    final pw = crop.pageSize.width;
    final ph = crop.pageSize.height;
    final f = crop.fraction;
    return SizedBox(
      width: 56,
      height: 56,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0x33000000)),
        ),
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: f.width * pw,
            height: f.height * ph,
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: pw,
                maxWidth: pw,
                minHeight: ph,
                maxHeight: ph,
                child: Transform.translate(
                  offset: Offset(-f.left * pw, -f.top * ph),
                  child: Image.memory(png,
                      width: pw,
                      height: ph,
                      fit: BoxFit.fill,
                      gaplessPlayback: true),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Un PDF già aperto in una scheda, offerto come sorgente dei ritagli senza
/// doverlo salvare e richiamare. [load] dà i byte dell'ultima versione della
/// scheda (anche con modifiche non salvate) e il documento aperto da quei byte.
class OpenSheetSource {
  const OpenSheetSource({
    required this.name,
    required this.load,
    this.page = 0,
  });

  final String name;

  /// La pagina in vista nella scheda, da 0: il selettore parte da lì.
  final int page;

  final ({Uint8List bytes, PdfDocument document}) Function() load;
}

/// Il risultato di "Componi foglio": il PDF creato e se va stampato subito.
class ComposeSheetResult {
  const ComposeSheetResult(this.bytes, {this.print = false});

  final Uint8List bytes;
  final bool print;
}

/// Apre "Componi foglio". Restituisce il PDF creato, o null se si annulla.
Future<ComposeSheetResult?> showComposeSheet(
  BuildContext context, {
  List<OpenSheetSource> openSources = const [],
}) =>
    Navigator.of(context).push<ComposeSheetResult>(
      MaterialPageRoute<ComposeSheetResult>(
        fullscreenDialog: true,
        builder: (_) => ComposeSheetScreen(openSources: openSources),
      ),
    );

class ComposeSheetScreen extends StatefulWidget {
  const ComposeSheetScreen({super.key, this.openSources = const []});

  final List<OpenSheetSource> openSources;

  @override
  State<ComposeSheetScreen> createState() => _ComposeSheetScreenState();
}

class _ComposeSheetScreenState extends State<ComposeSheetScreen> {
  final List<SheetCrop> _crops = [];
  List<SheetPlacement>? _savedPlacements;
  String? _message;

  Future<void> _pickPdf() async {
    try {
      final files = await pickPdfFiles(appL10n(context).fileTypePdf);
      if (files.isEmpty || !mounted) return;
      final file = files.first;
      final bytes = await file.readAsBytes();
      final document = PdfDocument.open(bytes);
      if (document.pageCount == 0) {
        setState(() => _message = 'Il PDF non ha pagine.');
        return;
      }
      if (!mounted) return;
      await _openPicker(file.name, bytes, document);
    } catch (e) {
      if (mounted) setState(() => _message = 'PDF non aperto: $e');
    }
  }

  /// Sceglie tra i PDF già aperti (anche più di uno) e, per ciascuno, apre il
  /// selettore del ritaglio sulla pagina che si sta guardando.
  Future<void> _pickOpen() async {
    final chosen = await showDialog<List<OpenSheetSource>>(
      context: context,
      builder: (_) => _OpenSourcesDialog(sources: widget.openSources),
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    for (final source in chosen) {
      if (!mounted) return;
      try {
        final loaded = source.load();
        if (loaded.document.pageCount == 0) {
          setState(() => _message = '${source.name} non ha pagine.');
          continue;
        }
        await _openPicker(source.name, loaded.bytes, loaded.document,
            initialPage: source.page);
      } catch (e) {
        if (mounted) setState(() => _message = '${source.name} non usato: $e');
      }
    }
  }

  Future<void> _openPicker(
      String name, Uint8List bytes, PdfDocument document,
      {int initialPage = 0}) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _CropPickerScreen(
          name: name,
          bytes: bytes,
          document: document,
          initialPage: initialPage,
          onAdd: (crop) => setState(() {
            _message = null;
            _savedPlacements = null;
            _crops.add(crop);
          }),
        ),
      ),
    );
  }

  Future<void> _openComposition() async {
    try {
      final file = await openFile(acceptedTypeGroups: [_compositionTypeGroup]);
      if (file == null || !mounted) return;
      final result = await decodeComposition(await file.readAsBytes());
      if (!mounted) return;
      setState(() {
        _message = null;
        _crops
          ..clear()
          ..addAll(result.crops);
        _savedPlacements = result.placements;
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'Composizione non aperta: $e');
    }
  }

  Future<void> _create() async {
    final result = await Navigator.of(context).push<ComposeSheetResult>(
      MaterialPageRoute<ComposeSheetResult>(
        builder: (_) => _SheetPreviewScreen(
          crops: List.of(_crops),
          initialPlacements: _savedPlacements,
        ),
      ),
    );
    if (result != null && mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Componi foglio'),
        actions: [
          IconButton(
            tooltip: 'Apri composizione…',
            icon: const Icon(Icons.folder_open_outlined),
            onPressed: _openComposition,
          ),
          if (_crops.isNotEmpty)
            IconButton(
              tooltip: 'Salva composizione',
              icon: const Icon(Icons.save_alt),
              onPressed: () =>
                  saveComposition(context, _crops, _savedPlacements),
            ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(_crops.isEmpty
                ? 'Aggiungi i ritagli: scegli un PDF, la pagina e disegna il '
                    'rettangolo sulla parte che ti serve. I ritagli vanno su '
                    'fogli A4, uno dopo l\'altro.'
                : 'Trascina per cambiare l\'ordine sul foglio.'),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Text(_message!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              itemCount: _crops.length,
              onReorderItem: (from, to) => setState(() {
                _savedPlacements = null;
                _crops.insert(to, _crops.removeAt(from));
              }),
              itemBuilder: (context, index) {
                final crop = _crops[index];
                return ListTile(
                  key: ObjectKey(crop),
                  leading: _CropThumbnail(crop),
                  title: Text(crop.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(crop.description),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Altro ritaglio da questo PDF',
                        icon: const Icon(Icons.add_box_outlined),
                        onPressed: () =>
                            _openPicker(crop.name, crop.sourceBytes, crop.source),
                      ),
                      IconButton(
                        tooltip: 'Togli',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() {
                          _savedPlacements = null;
                          _crops.removeAt(index);
                        }),
                      ),
                      ReorderableDragStartListener(
                        index: index,
                        child: const Icon(Icons.drag_handle),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (widget.openSources.isNotEmpty) ...[
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('compose-from-open'),
                            onPressed: _pickOpen,
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Da un PDF aperto'),
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('compose-from-file'),
                          onPressed: _pickPdf,
                          icon: const Icon(Icons.add),
                          label: const Text('Da un file…'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _crops.isEmpty ? null : _create,
                    child: const Text('Disponi sui fogli'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Fa scegliere una zona di una pagina di [document] (la pagina [initialPage],
/// da 0, e si può cambiare): si disegna il rettangolo, oppure si prende la
/// pagina intera. Restituisce la zona (`region` è nello spazio della pagina,
/// `page` la pagina, da 0), o null se si torna indietro senza sceglierla.
Future<SheetCrop?> pickPageZone(
  BuildContext context, {
  required String name,
  required Uint8List bytes,
  required PdfDocument document,
  int initialPage = 0,
}) {
  return Navigator.of(context).push<SheetCrop>(
    MaterialPageRoute<SheetCrop>(
      builder: (_) => _CropPickerScreen(
        name: name,
        bytes: bytes,
        document: document,
        initialPage: initialPage,
        pickOnce: true,
        onAdd: (_) {},
      ),
    ),
  );
}

/// La scelta fatta in [pickPageStrip]: la pagina (da 0), la striscia in
/// frazioni della pagina vista (0..1, origine in alto a sinistra) e lo spazio
/// che deve restare al suo posto, in punti. [horizontal] e' vero quando la
/// striscia e' orizzontale (conta l'altezza del rettangolo, su tutta la
/// larghezza della pagina).
class StripChoice {
  const StripChoice({
    required this.page,
    required this.strip,
    required this.gap,
    this.horizontal = false,
    this.lineOnly = false,
  });

  final int page;
  final Rect strip;
  final double gap;
  final bool horizontal;

  /// Vero quando il vuoto si toglie solo sulla riga del rettangolo, non su
  /// tutta la colonna o la riga della pagina.
  final bool lineOnly;
}

/// Fa scegliere una striscia di una pagina di [document], verticale o
/// orizzontale (il tasto Gira cambia l'orientamento): si disegna il rettangolo
/// sulla parte vuota (con i quadratini su angoli e lati per correggerlo) e con
/// un cursore si decide quanto spazio lasciare, da zero (la striscia sparisce)
/// fino a piu' del suo spessore (si allarga).
/// Restituisce la scelta, o null se si torna indietro.
Future<StripChoice?> pickPageStrip(
  BuildContext context, {
  required String name,
  required Uint8List bytes,
  required PdfDocument document,
  int initialPage = 0,
}) {
  return Navigator.of(context).push<StripChoice>(
    MaterialPageRoute<StripChoice>(
      builder: (_) => _CropPickerScreen(
        name: name,
        bytes: bytes,
        document: document,
        initialPage: initialPage,
        pickOnce: true,
        stripMode: true,
        onAdd: (_) {},
      ),
    ),
  );
}

/// Mostra una pagina del PDF e fa disegnare il rettangolo da ritagliare.
class _CropPickerScreen extends StatefulWidget {
  const _CropPickerScreen({
    required this.name,
    required this.bytes,
    required this.document,
    required this.onAdd,
    this.initialPage = 0,
    this.pickOnce = false,
    this.stripMode = false,
  });

  final String name;
  final Uint8List bytes;
  final PdfDocument document;
  final void Function(SheetCrop crop) onAdd;

  /// Vero quando si sceglie una striscia da togliere o allargare: invece della
  /// zona la schermata si chiude con una [StripChoice].
  final bool stripMode;

  /// Vero quando serve una sola zona (per esempio da esportare in Excel): la
  /// schermata si chiude con la zona scelta invece di raccogliere più ritagli.
  final bool pickOnce;

  /// La pagina da cui partire, da 0.
  final int initialPage;

  @override
  State<_CropPickerScreen> createState() => _CropPickerScreenState();
}

enum _CropDrag { none, draw, move, resize, zoom }

class _CropPickerScreenState extends State<_CropPickerScreen> {
  static const double _minSelection = 0.01;
  static const double _maxZoom = 6;
  static const double _grab = 26;

  int _page = 0;
  int _token = 0;
  int _added = 0;
  Uint8List? _png;
  String? _error;

  /// La parte scelta, in frazioni della pagina (0..1, origine in alto a sinistra).
  Rect? _sel;
  Rect? _selBefore;

  /// Solo in modalita' striscia: lo spazio da lasciare al posto della
  /// striscia, in punti.
  double _gap = 4;

  /// Solo in modalita' striscia: vero se la striscia e' orizzontale (conta
  /// l'altezza del rettangolo), falso se e' verticale (conta la larghezza).
  bool _horizontal = false;

  /// Solo in modalita' striscia: vero se il vuoto si toglie solo sulla riga
  /// del rettangolo.
  bool _lineOnly = false;

  /// Ingrandimento e spostamento dalla posizione centrata, in pixel.
  double _zoom = 1;
  Offset _pan = Offset.zero;

  // Gesto in corso.
  _CropDrag _drag = _CropDrag.none;
  int _pointers = 0;
  Offset _anchor = Offset.zero;
  bool _gl = false;
  bool _gt = false;
  bool _gr = false;
  bool _gb = false;
  double _baseZoom = 1;
  double _baseScale = 1;
  Offset _baseFraction = Offset.zero;

  // Misure dell'area di lavoro, messe da build.
  Size _viewport = Size.zero;
  Size _fit = Size.zero;

  @override
  void initState() {
    super.initState();
    _load(widget.initialPage.clamp(0, widget.document.pageCount - 1));
  }

  Future<void> _load(int index) async {
    final token = ++_token;
    setState(() {
      _page = index;
      _png = null;
      _sel = null;
      _selBefore = null;
      _zoom = 1;
      _pan = Offset.zero;
      _error = null;
    });
    try {
      final png = await renderPagePreview(widget.document.page(index));
      if (!mounted || token != _token) return;
      setState(() => _png = png);
    } catch (e) {
      if (mounted && token == _token) setState(() => _error = '$e');
    }
  }

  double get _aspect {
    final page = widget.document.page(_page);
    final size = pdfRegionDisplaySize(page.cropBox, page.rotation);
    return size.width / size.height;
  }

  bool get _selOk =>
      _sel != null &&
      _sel!.width >= _minSelection &&
      _sel!.height >= _minSelection;

  // ---- geometria ------------------------------------------------------

  Offset _origin(double zoom, Offset pan) => Offset(
        (_viewport.width - _fit.width * zoom) / 2 + pan.dx,
        (_viewport.height - _fit.height * zoom) / 2 + pan.dy,
      );

  Offset _clampPan(Offset pan, double zoom) {
    final maxX = math.max(0.0, (_fit.width * zoom - _viewport.width) / 2);
    final maxY = math.max(0.0, (_fit.height * zoom - _viewport.height) / 2);
    return Offset(
      pan.dx.clamp(-maxX, maxX).toDouble(),
      pan.dy.clamp(-maxY, maxY).toDouble(),
    );
  }

  /// Da un punto dell'area di lavoro alla frazione di pagina.
  Offset _toFraction(Offset p) {
    final o = _origin(_zoom, _pan);
    return Offset(
      (p.dx - o.dx) / (_fit.width * _zoom),
      (p.dy - o.dy) / (_fit.height * _zoom),
    );
  }

  Offset _clamp01(Offset f) => Offset(
        f.dx.clamp(0.0, 1.0).toDouble(),
        f.dy.clamp(0.0, 1.0).toDouble(),
      );

  /// Il rettangolo scelto nelle coordinate dell'area di lavoro.
  Rect _toViewport(Rect sel) {
    final o = _origin(_zoom, _pan);
    final w = _fit.width * _zoom;
    final h = _fit.height * _zoom;
    return Rect.fromLTRB(
      o.dx + sel.left * w,
      o.dy + sel.top * h,
      o.dx + sel.right * w,
      o.dy + sel.bottom * h,
    );
  }

  // ---- gesti ----------------------------------------------------------

  void _rebase(Offset focal, double scale) {
    _baseZoom = _zoom;
    _baseScale = scale;
    _baseFraction = _toFraction(focal);
  }

  void _onScaleStart(ScaleStartDetails d) {
    _pointers = d.pointerCount;
    _selBefore = _sel;
    _rebase(d.localFocalPoint, 1);
    if (d.pointerCount >= 2) {
      _drag = _CropDrag.zoom;
      return;
    }
    _beginSingle(d.localFocalPoint);
  }

  /// Un dito: sul bordo di un rettangolo lo corregge, dentro lo sposta,
  /// altrove ne disegna uno nuovo.
  void _beginSingle(Offset p) {
    _drag = _CropDrag.draw;
    _gl = _gt = _gr = _gb = false;
    final sel = _sel;
    if (sel != null) {
      final r = _toViewport(sel);
      final inX = p.dx >= r.left - _grab && p.dx <= r.right + _grab;
      final inY = p.dy >= r.top - _grab && p.dy <= r.bottom + _grab;
      var nearL = inY && (p.dx - r.left).abs() <= _grab;
      var nearR = inY && (p.dx - r.right).abs() <= _grab;
      var nearT = inX && (p.dy - r.top).abs() <= _grab;
      var nearB = inX && (p.dy - r.bottom).abs() <= _grab;
      if (nearL && nearR) {
        if ((p.dx - r.left).abs() <= (p.dx - r.right).abs()) {
          nearR = false;
        } else {
          nearL = false;
        }
      }
      if (nearT && nearB) {
        if ((p.dy - r.top).abs() <= (p.dy - r.bottom).abs()) {
          nearB = false;
        } else {
          nearT = false;
        }
      }
      if (nearL || nearR || nearT || nearB) {
        _drag = _CropDrag.resize;
        _gl = nearL;
        _gr = nearR;
        _gt = nearT;
        _gb = nearB;
        return;
      }
      if (r.contains(p)) {
        _drag = _CropDrag.move;
        return;
      }
    }
    _anchor = _clamp01(_toFraction(p));
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount != _pointers) {
      // Un dito in più o in meno: si riparte da qui.
      final wasZoom = _drag == _CropDrag.zoom;
      _pointers = d.pointerCount;
      _rebase(d.localFocalPoint, d.scale);
      if (_pointers >= 2) {
        if (!wasZoom) setState(() => _sel = _selBefore);
        _drag = _CropDrag.zoom;
      } else {
        _drag = _CropDrag.none;
      }
      return;
    }
    final w = _fit.width * _zoom;
    final h = _fit.height * _zoom;
    switch (_drag) {
      case _CropDrag.zoom:
        final ratio = _baseScale == 0 ? 1.0 : d.scale / _baseScale;
        final zoom = (_baseZoom * ratio).clamp(1.0, _maxZoom).toDouble();
        final nw = _fit.width * zoom;
        final nh = _fit.height * zoom;
        final left = d.localFocalPoint.dx - _baseFraction.dx * nw;
        final top = d.localFocalPoint.dy - _baseFraction.dy * nh;
        final pan = Offset(
          left - (_viewport.width - nw) / 2,
          top - (_viewport.height - nh) / 2,
        );
        setState(() {
          _zoom = zoom;
          _pan = _clampPan(pan, zoom);
        });
      case _CropDrag.draw:
        final cur = _clamp01(_toFraction(d.localFocalPoint));
        setState(() => _sel = Rect.fromPoints(_anchor, cur));
      case _CropDrag.move:
        final moving = _sel;
        if (moving == null) return;
        final nl = (moving.left + d.focalPointDelta.dx / w)
            .clamp(0.0, 1.0 - moving.width)
            .toDouble();
        final nt = (moving.top + d.focalPointDelta.dy / h)
            .clamp(0.0, 1.0 - moving.height)
            .toDouble();
        setState(
            () => _sel = Rect.fromLTWH(nl, nt, moving.width, moving.height));
      case _CropDrag.resize:
        final sizing = _sel;
        if (sizing == null) return;
        final dx = d.focalPointDelta.dx / w;
        final dy = d.focalPointDelta.dy / h;
        var rl = sizing.left;
        var rt = sizing.top;
        var rr = sizing.right;
        var rb = sizing.bottom;
        if (_gl) rl = (rl + dx).clamp(0.0, rr - _minSelection).toDouble();
        if (_gr) rr = (rr + dx).clamp(rl + _minSelection, 1.0).toDouble();
        if (_gt) rt = (rt + dy).clamp(0.0, rb - _minSelection).toDouble();
        if (_gb) rb = (rb + dy).clamp(rt + _minSelection, 1.0).toDouble();
        setState(() => _sel = Rect.fromLTRB(rl, rt, rr, rb));
      case _CropDrag.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails d) {
    if (_drag == _CropDrag.draw) {
      final sel = _sel;
      if (sel == null ||
          sel.width < _minSelection ||
          sel.height < _minSelection) {
        setState(() => _sel = _selBefore);
      }
    }
    _drag = _CropDrag.none;
    _pointers = 0;
  }

  void _zoomBy(double factor) {
    final zoom = (_zoom * factor).clamp(1.0, _maxZoom).toDouble();
    setState(() {
      _pan = _clampPan(_pan * (zoom / _zoom), zoom);
      _zoom = zoom;
    });
  }

  void _resetZoom() => setState(() {
        _zoom = 1;
        _pan = Offset.zero;
      });

  // ---- aggiunta -------------------------------------------------------

  void _add({required bool whole}) {
    final page = widget.document.page(_page);
    final box = page.cropBox;
    final rotation = page.rotation;
    final region = whole ? box : regionFromSelection(_sel!, box, rotation);
    final crop = SheetCrop(
      name: widget.name,
      source: widget.document,
      page: _page,
      region: region,
      rotation: rotation,
      sourceBytes: widget.bytes,
      pageSize: pdfRegionDisplaySize(box, rotation),
      fraction: whole ? const Rect.fromLTWH(0, 0, 1, 1) : _sel!,
      preview: _png,
    );
    widget.onAdd(crop);
    if (widget.pickOnce) {
      Navigator.of(context).pop(crop);
      return;
    }
    setState(() {
      _added++;
      _sel = null;
    });
  }

  // ---- striscia -------------------------------------------------------

  double get _pageWidthPt {
    final page = widget.document.page(_page);
    return pdfRegionDisplaySize(page.cropBox, page.rotation).width;
  }

  double get _pageHeightPt {
    final page = widget.document.page(_page);
    return pdfRegionDisplaySize(page.cropBox, page.rotation).height;
  }

  /// Lo spessore della striscia scelta, in punti: la larghezza se e' verticale,
  /// l'altezza se e' orizzontale.
  double get _stripWidthPt => _sel == null
      ? 0
      : stripThicknessPt(_pageWidthPt, _pageHeightPt, _sel!,
          horizontal: _horizontal);

  /// Gira la striscia di un quarto di giro: da verticale a orizzontale e
  /// viceversa. Il rettangolo gia' disegnato gira con lei, attorno al centro.
  void _rotateStrip() {
    setState(() {
      _horizontal = !_horizontal;
      final sel = _sel;
      if (sel != null) _sel = rotateStripSelection(sel, _aspect);
    });
  }

  /// Fino a dove arriva il cursore: il doppio della striscia (almeno 40 pt).
  double get _gapMax => math.max(_stripWidthPt * 2, 40.0);

  double get _gapNow => _gap.clamp(0.0, _gapMax).toDouble();

  void _applyStrip() {
    final sel = _sel;
    if (sel == null || !_selOk) return;
    Navigator.of(context).pop(StripChoice(
      page: _page,
      strip: sel,
      gap: _gapNow,
      horizontal: _horizontal && !_lineOnly,
      lineOnly: _lineOnly,
    ));
  }

  List<Widget> _stripControls() {
    String mm(double pt) => (pt * 25.4 / 72).round().toString();
    final ok = _selOk;
    final now = _gapNow;
    final before = _stripWidthPt;
    final what = now < before - 0.5
        ? 'riduci'
        : now > before + 0.5
            ? 'espandi'
            : 'invariato';
    final kind = _lineOnly
        ? 'solo riga'
        : _horizontal
            ? 'orizzontale'
            : 'verticale';
    return [
      Text(
        ok
            ? 'Fascia $kind. Spazio ora: ${mm(before)} mm. '
                'Dopo: ${mm(now)} mm ($what).'
            : 'Fascia $kind. Disegna il rettangolo sulla parte vuota.',
        textAlign: TextAlign.center,
      ),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextButton.icon(
            key: const ValueKey('strip-rotate'),
            onPressed: _png == null || _lineOnly ? null : _rotateStrip,
            icon: const Icon(Icons.rotate_90_degrees_cw_outlined),
            label: const Text('Gira'),
          ),
          const SizedBox(width: 12),
          FilterChip(
            key: const ValueKey('strip-line-only'),
            label: const Text('Solo riga'),
            selected: _lineOnly,
            onSelected: _png == null
                ? null
                : (v) => setState(() {
                      _lineOnly = v;
                      if (v && _horizontal) {
                        _horizontal = false;
                        final sel = _sel;
                        if (sel != null) {
                          _sel = rotateStripSelection(sel, _aspect);
                        }
                      }
                    }),
          ),
        ],
      ),
      Row(
        children: [
          const Text('Riduci'),
          Expanded(
            child: Slider(
              key: const ValueKey('strip-gap'),
              value: now,
              min: 0,
              max: _gapMax,
              onChanged: ok ? (v) => setState(() => _gap = v) : null,
            ),
          ),
          const Text('Espandi'),
        ],
      ),
      Row(
        children: [
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('strip-remove-all'),
              onPressed: ok ? () => setState(() => _gap = 0) : null,
              child: const Text('Togli tutto'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              key: const ValueKey('strip-apply'),
              onPressed: ok ? _applyStrip : null,
              child: const Text('Applica'),
            ),
          ),
        ],
      ),
    ];
  }

  Widget _workArea() {
    if (_error != null) return Center(child: Text('Pagina non disegnata: $_error'));
    if (_png == null) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(builder: (context, constraints) {
      final vw = constraints.maxWidth;
      final vh = constraints.maxHeight;
      var fw = vw;
      var fh = fw / _aspect;
      if (fh > vh) {
        fh = vh;
        fw = fh * _aspect;
      }
      _viewport = Size(vw, vh);
      _fit = Size(fw, fh);
      final pan = _clampPan(_pan, _zoom);
      final o = _origin(_zoom, pan);
      final sel = _sel;
      return ClipRect(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: _onScaleStart,
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          child: SizedBox(
            width: vw,
            height: vh,
            child: Stack(
              children: [
                Positioned(
                  left: o.dx,
                  top: o.dy,
                  width: fw * _zoom,
                  height: fh * _zoom,
                  child: Image.memory(_png!,
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true),
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _SelectionPainter(
                      sel == null ? null : _toViewport(sel),
                      band: sel == null || !widget.stripMode
                          ? null
                          : _stripBand(sel),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }

  /// La fascia che verra' tolta, nelle coordinate dell'area di lavoro: tutta
  /// la pagina in altezza (verticale) o in larghezza (orizzontale).
  Rect _stripBand(Rect sel) {
    final page = _toViewport(const Rect.fromLTWH(0, 0, 1, 1));
    final r = _toViewport(sel);
    if (_lineOnly) return r;
    return _horizontal
        ? Rect.fromLTRB(page.left, r.top, page.right, r.bottom)
        : Rect.fromLTRB(r.left, page.top, r.right, page.bottom);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.document.pageCount;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              widget.stripMode
                  ? 'Disegna un rettangolo sulla parte vuota. Trascina i '
                      'quadratini su angoli e lati per sistemarlo, con due dita '
                      'ingrandisci. Con Gira la fascia diventa orizzontale (o '
                      'torna verticale); con Solo riga il vuoto si toglie '
                      'solo sulla riga del rettangolo. Poi scegli quanto spazio lasciare.'
                  : widget.pickOnce
                      ? 'Trascina per scegliere la zona da portare in Excel. Con '
                          'due dita ingrandisci; trascina i bordi per correggerla.'
                      : 'Trascina per scegliere la parte. Con due dita ingrandisci; '
                          'trascina i bordi per correggerla.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: _workArea(),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Pagina precedente',
                icon: const Icon(Icons.chevron_left),
                onPressed: _page > 0 ? () => _load(_page - 1) : null,
              ),
              Text('Pagina ${_page + 1} di $count'),
              IconButton(
                tooltip: 'Pagina successiva',
                icon: const Icon(Icons.chevron_right),
                onPressed: _page < count - 1 ? () => _load(_page + 1) : null,
              ),
              const SizedBox(width: 8),
              IconButton(
                key: const ValueKey('crop-zoom-out'),
                tooltip: 'Riduci',
                icon: const Icon(Icons.zoom_out),
                onPressed: _zoom > 1 ? () => _zoomBy(1 / 1.5) : null,
              ),
              IconButton(
                key: const ValueKey('crop-zoom-in'),
                tooltip: 'Ingrandisci',
                icon: const Icon(Icons.zoom_in),
                onPressed: _zoom < _maxZoom ? () => _zoomBy(1.5) : null,
              ),
              IconButton(
                key: const ValueKey('crop-zoom-reset'),
                tooltip: 'Tutta la pagina in vista',
                icon: const Icon(Icons.fit_screen_outlined),
                onPressed: _zoom > 1 ? _resetZoom : null,
              ),
            ],
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_added > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _added == 1
                            ? '1 ritaglio aggiunto. Puoi tornare indietro o '
                                'aggiungerne altri.'
                            : '$_added ritagli aggiunti. Puoi tornare indietro '
                                'o aggiungerne altri.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  if (widget.stripMode)
                    ..._stripControls()
                  else
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _png == null
                              ? null
                              : () => _add(whole: true),
                          child: const Text('Pagina intera'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _selOk ? () => _add(whole: false) : null,
                          child: Text(
                              widget.pickOnce ? 'Usa la zona' : 'Aggiungi ritaglio'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Il rettangolo scelto, con le maniglie, nelle coordinate dell'area di lavoro.
class _SelectionPainter extends CustomPainter {
  const _SelectionPainter(this.rect, {this.band});

  final Rect? rect;

  /// Solo per la striscia: la fascia intera che verra' tolta, piu' chiara.
  final Rect? band;

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect;
    if (r == null) return;
    final b = band;
    if (b != null) {
      canvas.drawRect(b, Paint()..color = const Color(0x1A2196F3));
    }
    canvas.drawRect(r, Paint()..color = const Color(0x332196F3));
    canvas.drawRect(
      r,
      Paint()
        ..color = const Color(0xFF2196F3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final fill = Paint()..color = const Color(0xFFFFFFFF);
    final edge = Paint()
      ..color = const Color(0xFF2196F3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final cx = r.center.dx;
    final cy = r.center.dy;
    for (final point in [
      r.topLeft,
      Offset(cx, r.top),
      r.topRight,
      Offset(r.right, cy),
      r.bottomRight,
      Offset(cx, r.bottom),
      r.bottomLeft,
      Offset(r.left, cy),
    ]) {
      final handle = Rect.fromCenter(center: point, width: 14, height: 14);
      canvas.drawRect(handle, fill);
      canvas.drawRect(handle, edge);
    }
  }

  @override
  bool shouldRepaint(_SelectionPainter old) =>
      old.rect != rect || old.band != band;
}

/// Anteprima dei fogli A4: ogni ritaglio si trascina dove si vuole. I ritagli
/// si disegnano dalle immagini delle pagine, senza ricomporre il PDF a ogni
/// spostamento: il PDF vero si compone solo alla fine.
class _SheetPreviewScreen extends StatefulWidget {
  const _SheetPreviewScreen({required this.crops, this.initialPlacements});

  final List<SheetCrop> crops;
  final List<SheetPlacement>? initialPlacements;

  @override
  State<_SheetPreviewScreen> createState() => _SheetPreviewScreenState();
}

class _SheetPreviewScreenState extends State<_SheetPreviewScreen> {
  static const double _pageW = 595.28;
  static const double _pageH = 841.89;

  late List<SheetPlacement> _placements;
  int _sheet = 0;
  int? _selected;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final saved = widget.initialPlacements;
    _placements = saved != null && saved.length == widget.crops.length
        ? List.of(saved)
        : layoutSheetCrops([for (final c in widget.crops) c.size]);
    _normalize();
  }

  int get _sheets =>
      _placements.fold<int>(1, (m, p) => math.max(m, p.sheet + 1));

  /// La misura del ritaglio com'è sul foglio (con rotazione e scala).
  ({double width, double height}) _size(int i) {
    final base = widget.crops[i].size;
    final p = _placements[i];
    final odd = p.turns.isOdd;
    return (
      width: (odd ? base.height : base.width) * p.scale,
      height: (odd ? base.width : base.height) * p.scale,
    );
  }

  /// Toglie i fogli rimasti vuoti e rinumera gli altri.
  void _normalize() {
    final used = {for (final p in _placements) p.sheet}.toList()..sort();
    final map = {for (var i = 0; i < used.length; i++) used[i]: i};
    _placements = [
      for (final p in _placements)
        SheetPlacement(map[p.sheet]!, p.x, p.y, p.scale, p.turns),
    ];
    final sel = _selected;
    if (sel != null) {
      _sheet = _placements[sel].sheet;
    } else {
      _sheet = math.min(_sheet, _sheets - 1);
    }
  }

  void _moveTo(int index, double x, double y) {
    final p = _placements[index];
    final size = _size(index);
    _placements[index] = SheetPlacement(
      p.sheet,
      x.clamp(0.0, math.max(0.0, _pageW - size.width)),
      y.clamp(0.0, math.max(0.0, _pageH - size.height)),
      p.scale,
      p.turns,
    );
  }

  double _maxScale(int i) {
    final base = widget.crops[i].size;
    final odd = _placements[i].turns.isOdd;
    final w = odd ? base.height : base.width;
    final h = odd ? base.width : base.height;
    return math.max(0.2, math.min(_pageW / w, _pageH / h));
  }

  /// Cambia la misura tenendo fermo l'angolo in alto a sinistra.
  void _resize(int i, double scale) {
    final p = _placements[i];
    final base = widget.crops[i].size;
    final odd = p.turns.isOdd;
    final top = p.y + _size(i).height;
    final newHeight = (odd ? base.width : base.height) * scale;
    _placements[i] =
        SheetPlacement(p.sheet, p.x, top - newHeight, scale, p.turns);
    _moveTo(i, _placements[i].x, _placements[i].y);
  }

  /// Gira il ritaglio scelto di un quarto di giro, tenendo fermo il centro.
  void _rotate() {
    final i = _selected;
    if (i == null) return;
    final p = _placements[i];
    final current = _size(i);
    final cx = p.x + current.width / 2;
    final cy = p.y + current.height / 2;
    final turns = (p.turns + 1) % 4;
    final base = widget.crops[i].size;
    final odd = turns.isOdd;
    final w0 = odd ? base.height : base.width;
    final h0 = odd ? base.width : base.height;
    final scale = math.min(p.scale, math.min(_pageW / w0, _pageH / h0));
    setState(() {
      _placements[i] = SheetPlacement(
          p.sheet, cx - w0 * scale / 2, cy - h0 * scale / 2, scale, turns);
      _moveTo(i, _placements[i].x, _placements[i].y);
    });
  }

  void _moveSheet(int delta) {
    final i = _selected;
    if (i == null) return;
    final target = _placements[i].sheet + delta;
    if (target < 0) return;
    final p = _placements[i];
    _placements[i] = SheetPlacement(target, p.x, p.y, p.scale, p.turns);
    _moveTo(i, p.x, p.y);
    setState(_normalize);
  }

  Future<void> _create({bool print = false}) async {
    setState(() => _busy = true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    try {
      final bytes = composeSheets(widget.crops, placements: _placements);
      if (mounted) {
        Navigator.of(context).pop(ComposeSheetResult(bytes, print: print));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'PDF non creato: $e';
        });
      }
    }
  }

  Widget _sheetView(BoxConstraints constraints) {
    var w = constraints.maxWidth;
    var h = w * _pageH / _pageW;
    if (h > constraints.maxHeight) {
      h = constraints.maxHeight;
      w = h * _pageW / _pageH;
    }
    final k = w / _pageW;
    final children = <Widget>[
      const ColoredBox(color: Color(0xFFFFFFFF)),
    ];
    for (var i = 0; i < widget.crops.length; i++) {
      final p = _placements[i];
      if (p.sheet != _sheet) continue;
      final size = _size(i);
      final selected = _selected == i;
      children.add(Positioned(
        left: p.x * k,
        top: (_pageH - p.y - size.height) * k,
        width: size.width * k,
        height: size.height * k,
        child: GestureDetector(
          onTap: () => setState(() => _selected = i),
          onPanStart: (_) => setState(() => _selected = i),
          onPanUpdate: (d) {
            final q = _placements[i];
            setState(
                () => _moveTo(i, q.x + d.delta.dx / k, q.y - d.delta.dy / k));
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              _CropView(
                crop: widget.crops[i],
                turns: p.turns,
                width: size.width * k,
                height: size.height * k,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: selected ? const Color(0x222196F3) : null,
                  border: Border.all(
                    color: selected
                        ? const Color(0xFF2196F3)
                        : const Color(0x882196F3),
                    width: selected ? 2 : 1,
                  ),
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    color: const Color(0xFF2196F3),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('${i + 1}',
                        style: const TextStyle(
                            color: Color(0xFFFFFFFF), fontSize: 11)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ));
    }
    return SizedBox(
      width: w,
      height: h,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0x33000000)),
        ),
        child: Stack(fit: StackFit.expand, children: children),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sheets = _sheets;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Disponi sui fogli'),
        actions: [
          IconButton(
            tooltip: 'Salva composizione',
            icon: const Icon(Icons.save_alt),
            onPressed: () =>
                saveComposition(context, widget.crops, _placements),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(_error ??
                'Trascina i ritagli dove vuoi. Tocca un ritaglio per '
                    'ruotarlo, ridimensionarlo o spostarlo in un altro foglio.',
                style: _error == null
                    ? null
                    : TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Center(child: LayoutBuilder(builder: (context, c) {
                return _sheetView(c);
              })),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: _sheet > 0
                    ? () => setState(() {
                          _sheet--;
                          _selected = null;
                        })
                    : null,
              ),
              Text('Foglio ${_sheet + 1} di $sheets'),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: _sheet < sheets - 1
                    ? () => setState(() {
                          _sheet++;
                          _selected = null;
                        })
                    : null,
              ),
            ],
          ),
          if (_selected != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Text('Misura ${(_placements[_selected!].scale * 100).round()}%'),
                  Expanded(
                    child: Slider(
                      value: _placements[_selected!]
                          .scale
                          .clamp(0.1, _maxScale(_selected!)),
                      min: 0.1,
                      max: _maxScale(_selected!),
                      onChanged: (v) =>
                          setState(() => _resize(_selected!, v)),
                    ),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const ValueKey('compose-rotate'),
                          onPressed: _selected == null ? null : _rotate,
                          icon: const Icon(Icons.rotate_right),
                          label: const Text('Ruota'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed:
                              _selected == null ? null : () => _moveSheet(-1),
                          child: const Text('Foglio prima'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed:
                              _selected == null ? null : () => _moveSheet(1),
                          child: const Text('Foglio dopo'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('compose-create'),
                          onPressed: _busy ? null : () => _create(),
                          child: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Text('Crea PDF'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          key: const ValueKey('compose-create-print'),
                          onPressed:
                              _busy ? null : () => _create(print: true),
                          icon: const Icon(Icons.print_outlined),
                          label: const Text('Crea e stampa'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Il ritaglio com'è sul foglio, disegnato dall'immagine della pagina e
/// girato di [turns] quarti di giro.
class _CropView extends StatelessWidget {
  const _CropView({
    required this.crop,
    required this.turns,
    required this.width,
    required this.height,
  });

  final SheetCrop crop;
  final int turns;

  /// La misura sullo schermo del ritaglio già girato.
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final png = crop.preview;
    if (png == null) {
      return const ColoredBox(
        color: Color(0xFFEEEEEE),
        child: Center(child: Icon(Icons.crop)),
      );
    }
    final odd = turns.isOdd;
    final iw = odd ? height : width;
    final ih = odd ? width : height;
    final f = crop.fraction;
    final pw = f.width <= 0 ? iw : iw / f.width;
    final ph = f.height <= 0 ? ih : ih / f.height;
    return SizedBox(
      width: width,
      height: height,
      child: RotatedBox(
        quarterTurns: turns % 4,
        child: SizedBox(
          width: iw,
          height: ih,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: pw,
              maxWidth: pw,
              minHeight: ph,
              maxHeight: ph,
              child: Transform.translate(
                offset: Offset(-f.left * pw, -f.top * ph),
                child: Image.memory(png,
                    width: pw,
                    height: ph,
                    fit: BoxFit.fill,
                    gaplessPlayback: true),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Elenco dei PDF già aperti, a scelta multipla.
class _OpenSourcesDialog extends StatefulWidget {
  const _OpenSourcesDialog({required this.sources});

  final List<OpenSheetSource> sources;

  @override
  State<_OpenSourcesDialog> createState() => _OpenSourcesDialogState();
}

class _OpenSourcesDialogState extends State<_OpenSourcesDialog> {
  final Set<OpenSheetSource> _chosen = {};

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey('compose-open-dialog'),
      title: const Text('PDF aperti'),
      content: SizedBox(
        width: 360,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final source in widget.sources)
              CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                value: _chosen.contains(source),
                onChanged: (value) => setState(() {
                  if (value ?? false) {
                    _chosen.add(source);
                  } else {
                    _chosen.remove(source);
                  }
                }),
                title: Text(source.name,
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text('pagina ${source.page + 1} in vista'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annulla'),
        ),
        FilledButton(
          onPressed: _chosen.isEmpty
              ? null
              : () => Navigator.of(context).pop([
                    for (final source in widget.sources)
                      if (_chosen.contains(source)) source,
                  ]),
          child: Text(
              _chosen.length > 1 ? 'Continua (${_chosen.length})' : 'Continua'),
        ),
      ],
    );
  }
}
