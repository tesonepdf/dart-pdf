import 'dart:convert';

import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pdf_document/pdf_document.dart'
    show PdfExchangeFormat, PdfXdpPackage, pdfSniffExchangeFormat;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pdf_bookmark_source.dart';
import 'pdf_cache.dart';
import 'pdf_file_source.dart';
import 'pdf_mobile_source.dart';
import 'web_file_picker_stub.dart'
    if (dart.library.js_interop) 'web_file_picker.dart';

/// The runner channel for file operations the Flutter side cannot do itself:
/// macOS security-scoped bookmarks and reads, and revealing a file in the
/// platform file manager (macOS and Windows).
const _fileAccessChannel = MethodChannel('dev.milanko.dartpdf/file_access');

// The `label` shows in the native desktop file dialog's type-filter dropdown,
// so it is localized: the callers (which have a BuildContext) pass the resolved
// string in. Everything else is a stable platform identifier and stays put -
// desktop and web match on the extension, Android on the MIME type, iOS/macOS
// on the uniform type identifier; a group missing the field a platform filters
// by throws there.

/// The file filter for PDFs, labelled [label] (already localized by the caller).
XTypeGroup pdfTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['pdf'],
      mimeTypes: const ['application/pdf'],
      uniformTypeIdentifiers: const ['com.adobe.pdf'],
    );

/// Images accepted by the form tool's push-button fill and the image tool.
XTypeGroup imageTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['png', 'jpg', 'jpeg'],
      mimeTypes: const ['image/png', 'image/jpeg'],
      uniformTypeIdentifiers: const ['public.png', 'public.jpeg'],
    );

/// Plain text files (`.txt`), for "Export as plain text".
XTypeGroup textTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['txt'],
      mimeTypes: const ['text/plain'],
      uniformTypeIdentifiers: const ['public.plain-text'],
    );

/// Word files (`.docx`), for "Export as Word".
XTypeGroup wordTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['docx'],
      mimeTypes: const [_docxMime],
      uniformTypeIdentifiers: const ['org.openxmlformats.wordprocessingml.document'],
    );

const _docxMime =
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document';

/// PDFs, Word/Excel/PowerPoint/OpenDocument files and every common
/// photo/bitmap format, for the "open" picker.
XTypeGroup documentTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const [
        'pdf', 'jpg', 'jpeg', 'jpe', 'png', 'bmp', 'gif', 'webp', 'tif',
        'tiff', 'heic', 'heif', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', //
        'odt', 'ods', 'odp', 'rtf', 'csv',
      ],
      mimeTypes: const [
        'application/pdf',
        'image/*',
        'application/msword',
        _docxMime,
        'application/vnd.ms-excel',
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'application/vnd.ms-powerpoint',
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        'application/vnd.oasis.opendocument.text',
        'application/vnd.oasis.opendocument.spreadsheet',
        'application/vnd.oasis.opendocument.presentation',
        'application/rtf',
        'text/csv',
      ],
      uniformTypeIdentifiers: const [
        'com.adobe.pdf',
        'public.image',
        'com.microsoft.word.doc',
        'org.openxmlformats.wordprocessingml.document',
      ],
    );

/// Custom stamp bundles exported from the Manage Stamps dialog.
XTypeGroup stampBundleTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['json'],
      mimeTypes: const ['application/json'],
      uniformTypeIdentifiers: const ['public.json'],
    );

const _stampBundleFormat = 'dev.milanko.dartpdf.custom-stamps';

/// the reference viewer form-data and comment exchange files: FDF, XFDF and XDP (plus
/// plain `.xml`, which is how some producers name XFDF/XDP). The contents are
/// sniffed after the pick, so the extension list only narrows the dialog;
/// Apple pickers match on `public.data` because these formats have no
/// registered uniform type identifiers there.
XTypeGroup formDataTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['fdf', 'xfdf', 'xdp', 'xml'],
      mimeTypes: const [
        'application/vnd.fdf',
        'application/vnd.adobe.xfdf',
        'application/vnd.adobe.xdp+xml',
        'application/xml',
        'text/xml',
      ],
      uniformTypeIdentifiers: const ['public.data'],
    );

/// XDP packages for the Open dialog, next to [pdfTypeGroup]. Left out on
/// Apple platforms (see [openableTypeGroups]).
XTypeGroup xdpTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['xdp'],
      mimeTypes: const ['application/vnd.adobe.xdp+xml'],
    );

/// The Open dialog's filters: PDFs, plus XDP packages where the picker
/// filters by extension or MIME type. macOS/iOS filter by uniform type
/// identifier and XDP has none, so there an XDP comes in through "Import
/// form data" or a drop instead.
List<XTypeGroup> openableTypeGroups(String pdfLabel, String xdpLabel) => [
      documentTypeGroup(pdfLabel),
      if (defaultTargetPlatform != TargetPlatform.macOS &&
          defaultTargetPlatform != TargetPlatform.iOS)
        xdpTypeGroup(xdpLabel),
    ];

/// Picks an FDF/XFDF/XDP file and returns its name and bytes, or null when
/// the dialog was cancelled.
Future<(String, Uint8List)?> pickFormDataFile(String label) async {
  final file = await openFile(acceptedTypeGroups: [formDataTypeGroup(label)]);
  if (file == null) return null;
  return (file.name, await file.readAsBytes());
}

/// A PDF the user picked to open, or null when the dialog was cancelled.
class PickedPdf {
  const PickedPdf(this.name, this.bytes, {this.path, this.bookmark});

  final String name;
  final Uint8List bytes;

  /// The on-disk path on desktop platforms (null on web/mobile, where the
  /// picker hands back a sandboxed copy). The origin for in-place save.
  final String? path;

  /// macOS security-scoped bookmark for [path], when available. Stored with
  /// recents/session entries so sandboxed folders can be reopened later.
  final String? bookmark;
}

/// A file the mobile reference picker handed back: a native [token] pointing at
/// the *original* file (not a sandbox copy), its display [name], the [length]
/// when the provider reports it, and whether the reference is [seekable] (so
/// ranged reads are worth attempting - see #364), when that is already known.
class MobilePickedPdf {
  const MobilePickedPdf({
    required this.token,
    required this.name,
    this.length,
    this.provider,
    this.seekable,
    this.writable = false,
  });

  /// Vero se il selettore ha ottenuto il permesso di scrittura persistente:
  /// "Salva" riscrive questo file ([saveBytesToMobileUri]). Falso per i
  /// provider di sola lettura: li "Salva" tratta come un documento da
  /// salvare con un nome.
  final bool writable;

  /// Opaque native reference (Android persisted `content://` Uri; iOS
  /// security-scoped bookmark). Passed back to [pdfByteSourceForMobileToken].
  final String token;
  final String name;
  final int? length;

  /// A non-secret provider identifier supplied by the runner. Android reports
  /// the content URI authority; iOS reports the iCloud container display name
  /// when available and otherwise a generic File Provider label. Unlike
  /// [token], this is safe to include in exported diagnostics.
  final String? provider;

  /// Whether native ranged reads over [token] are random-access. False for a
  /// non-seekable pipe (many cloud providers), where the caller streams whole
  /// instead of opening progressively. Null when the runner left it unprobed:
  /// answering it can download the whole file from a cloud provider, so the
  /// pick comes back without it and [probeMobileSeekable] asks once a loading
  /// tab is up.
  final bool? seekable;
}

/// Whether this platform can pick a mobile file *by reference* (Android/iOS,
/// off-web) and read ranges from it natively - the mobile counterpart of
/// [progressiveOpenSupported]. The OS pickers otherwise copy the whole file
/// into the sandbox before the app sees a byte, paying the full cloud transport
/// up front (#364); the reference picker keeps the original so ranged reads can
/// first-paint from a few MB. Whether ranged reads actually help depends on the
/// provider (a non-seekable SAF pipe streams whole) - probed per pick.
bool get supportsMobileProgressiveOpen =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Opens the reference-based mobile document picker and returns one entry per
/// chosen PDF (empty when cancelled). Each entry carries a native [token] to
/// the original file and only metadata the provider can answer without
/// fetching content, so the app can show the file as loading the moment the
/// picker closes. Throws
/// [MissingPluginException] on a runner without the channel, so callers can
/// fall back to the copy-based [pickPdfFiles].
Future<List<MobilePickedPdf>> pickPdfMobileReferences() async {
  final picked = await mobileFileChannel
      .invokeListMethod<Map<Object?, Object?>>('pickDocuments');
  if (picked == null) return const [];
  final out = <MobilePickedPdf>[];
  for (final entry in picked) {
    final token = entry['token'] as String?;
    if (token == null || token.isEmpty) continue;
    final rawLength = (entry['length'] as num?)?.toInt();
    out.add(MobilePickedPdf(
      token: token,
      name: (entry['name'] as String?) ?? 'document.pdf',
      length: rawLength != null && rawLength >= 0 ? rawLength : null,
      provider: entry['provider'] as String?,
      seekable: entry['seekable'] as bool?,
      writable: entry['writable'] == true,
    ));
  }
  return out;
}

/// Se "Salva" puo' riscrivere direttamente un file scelto o salvato su questo
/// sistema tramite il suo indirizzo (Android: permesso di scrittura
/// persistente sul file o sulla cartella di salvataggio; iOS: segnalibro del
/// file scelto).
bool get supportsMobileInPlaceSave =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Legge tutto il file [uri] (Android), per riaprire un documento dal file
/// vero e non da una copia vecchia. Lancia un errore se non si puo' leggere
/// (permesso tolto, file spostato): chi chiama ripiega sulla copia privata.
Future<Uint8List> readMobileUri(String uri) async {
  final bytes = await mobileFileChannel
      .invokeMethod<Uint8List>('readUri', {'token': uri});
  if (bytes == null) throw StateError('Lettura vuota: $uri');
  return bytes;
}

/// Riscrive il file [uri] con [bytes] (Android). Il risultato dice se e'
/// riuscito; in caso di errore (permesso tolto, file spostato) chi chiama
/// ripiega su "Salva con nome" e le modifiche restano nella scheda.
Future<SaveResult> saveBytesToMobileUri(Uint8List bytes, String uri,
    {required String name}) async {
  try {
    final reply = await mobileFileChannel
        .invokeMethod<Object?>('writeUri', {'token': uri, 'bytes': bytes});
    // iOS risponde con il segnalibro rinnovato quando quello vecchio era
    // scaduto: da ora vale il nuovo. Android risponde `true`.
    return SaveResult.rewritten(name, reply is String ? reply : uri);
  } catch (e) {
    return SaveResult.failed(e);
  }
}

/// Whether ranged reads over a mobile pick's [token] are random-access. Can
/// take as long as downloading the file: many cloud providers (OneDrive's
/// Android provider, any iOS File Provider under a coordinated read) fetch the
/// whole thing before they hand over a readable handle. False on any failure,
/// which streams the reference whole - never worse than the old copy.
Future<bool> probeMobileSeekable(String token) async {
  try {
    return await mobileFileChannel
            .invokeMethod<bool>('probeSeekable', {'token': token}) ??
        false;
  } catch (_) {
    return false;
  }
}

/// A ranged [PdfByteSource] over a mobile pick's native [token], so the app can
/// open it progressively via [PdfDocument.openSource] and stream the rest in
/// behind the first paint - the mobile counterpart of [pdfByteSourceForPath].
PdfByteSource pdfByteSourceForMobileToken(
  String token, {
  PdfCancelToken? cancelToken,
  void Function(int received, int? total)? onProgress,
}) =>
    PdfMobileByteSource(
      token,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );

/// Opens the system file picker for a PDF. Returns null when the user cancels.
///
/// On the web this reads the picked file's bytes from the browser file itself
/// (see [pickPdfFileWeb]) instead of going through `file_selector`, whose
/// blob-URL XFiles hang on `readAsBytes()` under the deployed site's
/// cross-origin isolation.
Future<XFile?> pickPdfFile(String pdfLabel) => kIsWeb
    ? pickPdfFileWeb()
    : openFile(acceptedTypeGroups: [pdfTypeGroup(pdfLabel)]);

/// Like [pickPdfFiles], but also accepts photos and bitmaps (they open as a
/// one-page PDF).
Future<List<XFile>> pickDocumentFiles(String label) => kIsWeb
    ? pickDocumentFilesWeb()
    : openFiles(acceptedTypeGroups: [documentTypeGroup(label)]);

/// Opens the system file picker for one or more PDFs. Returns an empty list
/// when the user cancels. On the web, reads through the browser file (see
/// [pickPdfFilesWeb]) for the same reason as [pickPdfFile].
Future<List<XFile>> pickPdfFiles(String pdfLabel) => kIsWeb
    ? pickPdfFilesWeb()
    : openFiles(acceptedTypeGroups: [pdfTypeGroup(pdfLabel)]);

/// [pickPdfFiles] for the Open action: PDFs, plus XDP packages where the
/// platform picker can offer them ([openableTypeGroups]). An XDP opens as the
/// PDF it embeds, with its data filled in - see [pdfFromXdpPackage].
Future<List<XFile>> pickOpenableFiles(String pdfLabel, String xdpLabel) =>
    kIsWeb
        ? pickDocumentFilesWeb()
        : openFiles(acceptedTypeGroups: openableTypeGroups(pdfLabel, xdpLabel));

/// When [bytes] are an XDP package, the PDF it embeds with the package's form
/// data (and comments) applied - what opening the `.xdp` in the reference viewer shows.
/// Null when [bytes] are anything else. Throws [StateError] for a package that
/// only references its PDF, and [FormatException] for a malformed one.
Uint8List? pdfFromXdpPackage(Uint8List bytes) {
  if (pdfSniffExchangeFormat(bytes) != PdfExchangeFormat.xdp) return null;
  return PdfXdpPackage.parse(bytes).toPdf();
}

/// The tab title for a PDF opened out of an XDP package: `form.xdp` reads
/// `form.pdf`, so a later Save As suggests a PDF name.
String pdfTitleForXdp(String name) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  return '$stem.pdf';
}

/// Opens the system file picker and reads the chosen PDF. Returns null when
/// the user cancels. Throws if the file can't be read - callers surface that.
Future<PickedPdf?> pickPdf(String pdfLabel) async {
  final file = await pickPdfFile(pdfLabel);
  if (file == null) return null;
  final path = originPathForPickedFile(file);
  final bytes = await file.readAsBytes();
  final bookmark = await securityBookmarkForPath(path);
  return PickedPdf(file.name, bytes, path: path, bookmark: bookmark);
}

/// The picked file's writable origin on desktop, or null on web/mobile where
/// the path is only a tmp/sandbox location.
String? originPathForPickedFile(XFile file) => (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.macOS ||
            defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux))
    ? file.path
    : null;

bool get _isMacOSDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

bool get _isWindowsDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Creates a security-scoped bookmark for [path] on macOS.
///
/// Returns null on other platforms, when [path] is absent, or when the native
/// side cannot create a bookmark. Callers still keep the path and fall back to
/// normal `XFile` I/O, preserving the old behavior.
Future<String?> securityBookmarkForPath(String? path) async {
  if (!_isMacOSDesktop || path == null || path.isEmpty) return null;
  try {
    final data = await _fileAccessChannel.invokeMethod<Uint8List>(
      'bookmarkForPath',
      {'path': path},
    );
    return data == null || data.isEmpty ? null : base64Encode(data);
  } on MissingPluginException {
    return null;
  } catch (_) {
    return null;
  }
}

/// Picks a PDF and returns just its bytes (null when cancelled) - the source
/// for "Insert PDF…" and document comparison.
Future<Uint8List?> pickPdfBytes(String pdfLabel) async {
  final file = await openFile(acceptedTypeGroups: [pdfTypeGroup(pdfLabel)]);
  return file?.readAsBytes();
}

/// Picks an image and returns its bytes - used by the form image picker and
/// the insert-image tool.
Future<Uint8List?> pickImageBytes(String imageLabel) async {
  final file = await openFile(acceptedTypeGroups: [imageTypeGroup(imageLabel)]);
  return file?.readAsBytes();
}

/// Encodes custom stamps as a portable JSON bundle.
String encodeCustomStampBundle(List<PdfCustomStamp> stamps) {
  const encoder = JsonEncoder.withIndent('  ');
  return encoder.convert({
    'format': _stampBundleFormat,
    'version': 1,
    'stamps': [
      for (final stamp in stamps) jsonDecode(stamp.encode()),
    ],
  });
}

/// Decodes a custom stamp JSON bundle.
///
/// Accepts the current `{stamps: [...]}` bundle shape and a plain JSON list
/// for easier recovery from manually-edited exports.
List<PdfCustomStamp> decodeCustomStampBundle(String source) {
  final decoded = jsonDecode(source);
  final rawStamps = switch (decoded) {
    {'stamps': final List stamps} => stamps,
    final List stamps => stamps,
    _ => throw const FormatException('Stamp bundle has no stamps list'),
  };
  return List.unmodifiable([
    for (final raw in rawStamps) _decodeCustomStampEntry(raw),
  ]);
}

PdfCustomStamp _decodeCustomStampEntry(Object? raw) {
  final stamp = switch (raw) {
    String json => PdfCustomStamp.decode(json),
    Map<String, dynamic> map => PdfCustomStamp.decode(jsonEncode(map)),
    Map map => PdfCustomStamp.decode(jsonEncode(map)),
    _ => null,
  };
  if (stamp == null) throw const FormatException('Invalid stamp entry');
  return stamp;
}

/// Opens a JSON stamp bundle and returns the stamps inside it.
Future<List<PdfCustomStamp>?> importCustomStamps(String stampLabel) async {
  final file =
      await openFile(acceptedTypeGroups: [stampBundleTypeGroup(stampLabel)]);
  if (file == null) return null;
  return decodeCustomStampBundle(utf8.decode(await file.readAsBytes()));
}

/// Ensures [name] ends in `.pdf`, falling back to a default stem.
String ensurePdfName(String name) {
  var trimmed = name.trim();
  if (trimmed.isEmpty) trimmed = 'document';
  return ensurePdfExtension(trimmed);
}

/// Appends `.pdf` to [path] unless it already ends with it (case-insensitive).
/// The desktop save dialog lets the user clear or change the extension, so the
/// path it hands back can lack one - exported and saved files must still open
/// as PDFs.
String ensurePdfExtension(String path) =>
    path.toLowerCase().endsWith('.pdf') ? path : '$path.pdf';

/// Appends `.json` to [path] unless it already ends with it
/// (case-insensitive).
String ensureJsonExtension(String path) =>
    path.toLowerCase().endsWith('.json') ? path : '$path.json';

/// Un nome di file valido ovunque. Android non ammette `/` in un nome (e la
/// memoria condivisa rifiuta anche `\`): si usano due caratteri identici
/// all'aspetto, "∕" (U+2215) e "＼" (U+FF3C), cosi' "contratto 14/11/2026"
/// resta leggibile come l'hai scritto. Gli altri caratteri non ammessi
/// (`: * ? " < > |`) diventano trattini. Spazi doppi e ai bordi si tolgono.
String safeFileName(String name) => name
    .replaceAll('/', '\u2215')
    .replaceAll(r'\', '\uFF3C')
    .replaceAll(RegExp(r'[:*?"<>|]'), '-')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// The outcome of a save, with a message suitable for a toast (null = the
/// user cancelled, so say nothing).
class SaveResult {
  const SaveResult._(this.message,
      {this.path, this.succeeded = false, this.savedName, this.uri});

  /// A user-visible confirmation, or null when the action was cancelled.
  final String? message;

  /// Where it landed on disk, when that's a stable writable path (desktop
  /// save dialog). Null for downloads / share-sheet / cancellation.
  final String? path;

  /// Il nome del file scritto quando non c'e' un percorso (cartella scelta su
  /// Android): la scheda lo adotta come titolo, cosi' il Salva successivo
  /// aggiorna lo stesso file invece di riscriverne un altro.
  final String? savedName;

  /// Android: indirizzo (`content://`) del file appena scritto. La scheda lo
  /// ricorda e "Salva" riscrive proprio quel file, qualunque sia il nome.
  final String? uri;

  /// True when the document was actually written somewhere - the caller uses
  /// this to clear the dirty state and record a recent file.
  final bool succeeded;

  static const cancelled = SaveResult._(null);
  factory SaveResult.saved(String path) =>
      SaveResult._('Saved to $path', path: path, succeeded: true);
  factory SaveResult.downloaded(String name) =>
      SaveResult._('Downloaded $name', succeeded: true);
  factory SaveResult.savedCount(int count, String directory) =>
      SaveResult._('Saved $count files to $directory', succeeded: true);
  factory SaveResult.downloadedCount(int count) =>
      SaveResult._('Downloaded $count files', succeeded: true);
  factory SaveResult.savedInFolder(String folder, String name,
          {String? uri}) =>
      SaveResult._('Salvato in $folder: $name',
          succeeded: true, savedName: name, uri: uri);

  /// "Salva" ha riscritto il file gia' scelto o gia' salvato ([uri]).
  factory SaveResult.rewritten(String name, String uri) =>
      SaveResult._('Salvato: $name',
          succeeded: true, savedName: name, uri: uri);
  factory SaveResult.shared() => const SaveResult._('Shared', succeeded: true);
  factory SaveResult.failed(Object error) =>
      SaveResult._('Save failed: $error');
}

SaveResult _saveResultFromShare(ShareResult result) =>
    result.status == ShareResultStatus.success
        ? SaveResult.shared()
        : SaveResult.cancelled;

/// Reads a PDF straight from a known on-disk [path] - used to reopen a recent
/// file. Throws if it can't be read (caller drops the stale recent entry).
///
/// On macOS, [bookmark] reactivates the user's original security-scoped access
/// before reading. This is required for sandboxed locations such as OneDrive's
/// CloudStorage folder after an app restart.
Future<Uint8List> readPdfAtPath(String path, {String? bookmark}) async {
  // The byte-snapshot store gets first refusal. On the web a recent/session
  // entry is an IndexedDB blob keyed under [path] and there's no filesystem to
  // fall back to, so the web store returns the bytes (or throws on a miss, which
  // drops the stale entry). Native keeps its snapshot as a real file, so its
  // store declines here (returns null) and we read [path] off disk below.
  final cached = await readCachedPdf(path);
  if (cached != null) return cached;
  if (_isMacOSDesktop && bookmark != null && bookmark.isNotEmpty) {
    try {
      final bytes = await _fileAccessChannel.invokeMethod<Uint8List>(
        'readFile',
        {'path': path, 'bookmark': bookmark},
      );
      if (bytes != null) return bytes;
    } catch (_) {
      // Fall through to the generic path read below.
    }
  }
  return XFile(path).readAsBytes();
}

/// Whether opening [path] progressively (first paint from ranged reads, full
/// bytes streamed in behind it) is worthwhile on this platform. Desktop only:
/// the big cloud-synced documents this pays off for live behind a real file
/// path, and web/mobile picks hand back bytes (or a throwaway sandbox copy)
/// that are already fully in memory.
bool progressiveOpenSupported(String? path) =>
    supportsInPlaceSave && path != null && path.isNotEmpty;

/// A ranged [PdfByteSource] for a local file, so the app can open it
/// progressively via [PdfDocument.openSource] and stream the rest in behind the
/// first paint. On sandboxed macOS a bookmarked reopen must reactivate its
/// security scope, so it reads through the native runner
/// ([PdfBookmarkFileByteSource]); every other desktop path reads directly with
/// a `RandomAccessFile` ([PdfFileByteSource]).
PdfByteSource pdfByteSourceForPath(
  String path, {
  String? bookmark,
  PdfCancelToken? cancelToken,
  void Function(int received, int? total)? onProgress,
}) {
  if (_isMacOSDesktop && bookmark != null && bookmark.isNotEmpty) {
    return PdfBookmarkFileByteSource(
      bookmark: bookmark,
      cancelToken: cancelToken,
      onProgress: onProgress,
    );
  }
  return PdfFileByteSource(
    path,
    cancelToken: cancelToken,
    onProgress: onProgress,
  );
}

/// Whether the current platform can open a local file's containing folder in
/// the system file manager. Desktop only: mobile/web origins are either absent
/// or not meaningful outside the app sandbox.
bool get supportsOpenContainingFolder => supportsInPlaceSave;

/// User-facing label for the tab context-menu action that opens a tab's source
/// folder in the platform file manager.
String get openContainingFolderLabel {
  if (defaultTargetPlatform == TargetPlatform.macOS) return 'Open in Finder';
  if (defaultTargetPlatform == TargetPlatform.windows) {
    return 'Open in File Explorer';
  }
  return 'Open containing folder';
}

/// Returns the parent directory for a platform path without importing dart:io
/// (this library must keep compiling for web). Handles both POSIX and Windows
/// separators, plus simple roots like `/` and `C:\`.
String? containingFolderPath(String path) {
  var trimmed = path.trim();
  if (trimmed.isEmpty) return null;
  while (
      trimmed.length > 1 && (trimmed.endsWith('/') || trimmed.endsWith(r'\'))) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  final slash = trimmed.lastIndexOf('/');
  final backslash = trimmed.lastIndexOf(r'\');
  final index = slash > backslash ? slash : backslash;
  if (index < 0) return null;
  if (index == 0) return trimmed.substring(0, 1);
  // Preserve `C:\` as the parent of `C:\file.pdf`.
  if (index == 2 && trimmed.length > 1 && trimmed[1] == ':') {
    return trimmed.substring(0, 3);
  }
  return trimmed.substring(0, index);
}

/// Reveals [path] in the platform file manager - Finder and File Explorer
/// select the file itself, the Linux file manager gets its containing folder.
/// Returns false when there is no usable origin path or the platform refuses
/// the request.
///
/// Finder needs the selected file rather than its parent directory: a
/// sandboxed macOS app can hold a security-scoped grant for a OneDrive file
/// without having access to the file's containing folder. [bookmark]
/// reactivates that grant while Finder handles the reveal request.
///
/// Windows goes through the runner
/// (`SHOpenFolderAndSelectItems`, windows/runner/file_dialogs.cpp) instead of
/// shell-executing a `file:` URL for the folder. Asking the shell to "open" a
/// folder URL is a navigation request that Explorer is free to serve from a
/// window it already has - with the default "open each folder in the same
/// window" it hands back whatever that window was showing, so a document saved
/// somewhere new appeared to reveal its *old* location. Selecting the file is
/// unambiguous, points at the file the user just saved, and matches what
/// Finder already does. A runner without the method (an older build) falls
/// back to the folder launch below rather than failing.
Future<bool> openContainingFolder(String? path, {String? bookmark}) async {
  if (!supportsOpenContainingFolder || path == null) return false;
  final folder = containingFolderPath(path);
  if (folder == null) return false;
  if (_isMacOSDesktop) {
    try {
      return await _fileAccessChannel.invokeMethod<bool>(
            'revealFile',
            {
              'path': path,
              if (bookmark != null && bookmark.isNotEmpty) 'bookmark': bookmark,
            },
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
  if (_isWindowsDesktop) {
    try {
      final revealed = await _fileAccessChannel.invokeMethod<bool>(
        'revealFile',
        {'path': path},
      );
      if (revealed ?? false) return true;
    } on MissingPluginException {
      // No reveal in this runner; the folder launch below still works.
    } catch (_) {
      // Explorer refused the selection (a deleted file, a shell that cannot
      // parse the path) - opening the folder is still better than nothing.
    }
  }
  // `Uri.file` picks its separator rules from the *host* by default, which is
  // the process running the code rather than the platform being targeted -
  // fine in production, wrong under a test that overrides the platform. Say
  // which shape [folder] has.
  return launchUrl(
    Uri.file(folder, windows: _isWindowsDesktop),
    mode: LaunchMode.externalApplication,
  );
}

/// Whether the current platform supports overwriting a file in place by path.
/// Desktop only: web has no filesystem, and mobile content URIs are typically
/// read-only, so those save-as instead.
bool get supportsInPlaceSave =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.macOS ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux);

/// Overwrites the file at [path] with [bytes] (in-place save).
///
/// On macOS, [bookmark] reactivates the security-scoped origin before writing.
/// Other platforms use [XFile.saveTo] rather than dart:io so this file still
/// compiles for web, where [supportsInPlaceSave] is false and this is never
/// called.
Future<SaveResult> saveBytesToPath(
  Uint8List bytes,
  String path, {
  String? bookmark,
}) async {
  try {
    if (_isMacOSDesktop && bookmark != null && bookmark.isNotEmpty) {
      try {
        final ok = await _fileAccessChannel.invokeMethod<bool>(
          'writeFile',
          {'path': path, 'bookmark': bookmark, 'bytes': bytes},
        );
        if (ok == true) return SaveResult.saved(path);
      } catch (_) {
        // Fall through to the generic path write below.
      }
    }
    await XFile.fromData(bytes, mimeType: 'application/pdf').saveTo(path);
    return SaveResult.saved(path);
  } catch (e) {
    return SaveResult.failed(e);
  }
}

/// Save-as with whatever the platform offers: a save dialog on desktop, a
/// browser download on the web, the share sheet on phones and tablets (where
/// apps can't write outside their sandbox directly).
Future<SaveResult> saveBytesAs(
  BuildContext context,
  Uint8List bytes,
  String suggestedName, {
  required String pdfLabel,
}) async {
  final name = ensurePdfName(suggestedName);
  final file = XFile.fromData(bytes, mimeType: 'application/pdf', name: name);

  if (kIsWeb) {
    await file.saveTo(name);
    return SaveResult.downloaded(name);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        // iOS builds the share sheet header from this; without it the
        // header shows only "PDF • 407 KB", no file name.
        title: name,
        // required on iPad: the share popover anchors to this rect
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [pdfTypeGroup(pdfLabel)],
      );
      if (location == null) return SaveResult.cancelled;
      // The dialog returns the path verbatim - if the user cleared or changed
      // the extension, force `.pdf` so the file still opens as a PDF.
      final path = ensurePdfExtension(location.path);
      try {
        await file.saveTo(path);
        return SaveResult.saved(path);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}

/// One PDF handed to [shareDocumentsAs]: its bytes and the file name it
/// should carry (`.pdf` is added when missing).
typedef SharedDocument = ({Uint8List bytes, String name});

/// [saveBytesAs] for several PDFs at once: one share sheet carrying every file
/// on phones and tablets, a download per file on the web, and on desktop a
/// folder picker that receives a copy of each. Copies never overwrite: a name
/// already taken in the folder (or earlier in this batch) gets ` (2)`, ` (3)`
/// and so on.
Future<SaveResult> shareDocumentsAs(
  BuildContext context,
  List<SharedDocument> documents,
) async {
  if (documents.isEmpty) return SaveResult.cancelled;
  final names = _uniqueNames([for (final d in documents) d.name]);
  final files = [
    for (var i = 0; i < documents.length; i++)
      XFile.fromData(documents[i].bytes,
          mimeType: 'application/pdf', name: names[i]),
  ];

  if (kIsWeb) {
    for (var i = 0; i < files.length; i++) {
      await files[i].saveTo(names[i]);
    }
    return SaveResult.downloadedCount(files.length);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: files,
        fileNameOverrides: names,
        // required on iPad: the share popover anchors to this rect
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final directory = await getDirectoryPath();
      if (directory == null) return SaveResult.cancelled;
      final separator =
          directory.contains('\\') && !directory.contains('/') ? '\\' : '/';
      final base =
          directory.endsWith(separator) ? directory : '$directory$separator';
      try {
        for (var i = 0; i < files.length; i++) {
          await files[i].saveTo(await _freePath(base, names[i]));
        }
        return SaveResult.savedCount(files.length, directory);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}

/// [names] made `.pdf` and distinct (case-insensitively, as macOS and Windows
/// file systems compare them), suffixing repeats with ` (2)`, ` (3)`, ...
List<String> _uniqueNames(List<String> names) {
  final seen = <String>{};
  return [
    for (final raw in names)
      () {
        final name = ensurePdfName(raw);
        var candidate = name;
        for (var n = 2; !seen.add(candidate.toLowerCase()); n++) {
          candidate = _numberedName(name, n);
        }
        return candidate;
      }(),
  ];
}

/// `report.pdf` -> `report (n).pdf`.
String _numberedName(String name, int n) {
  final dot = name.lastIndexOf('.');
  return dot <= 0
      ? '$name ($n)'
      : '${name.substring(0, dot)} ($n)${name.substring(dot)}';
}

/// The first of `base + name`, `base + name (2)`, ... that does not exist on
/// disk yet, so a batch copy never overwrites a file.
Future<String> _freePath(String base, String name) async {
  for (var n = 1;; n++) {
    final path = '$base${n == 1 ? name : _numberedName(name, n)}';
    try {
      await XFile(path).length();
    } catch (_) {
      return path; // nothing there
    }
  }
}

/// Exports user-managed custom stamps as a portable JSON bundle.
Future<SaveResult> exportCustomStampsAs(
  BuildContext context,
  List<PdfCustomStamp> stamps, {
  required String stampLabel,
}) =>
    saveJsonAs(context, encodeCustomStampBundle(stamps), 'dartpdf-stamps.json',
        typeLabel: stampLabel);

/// Save-as for a JSON document, with the same platform behaviour as
/// [saveBytesAs]: a save dialog on desktop, a browser download on the web,
/// the share sheet on phones. [name] should carry `.json`.
Future<SaveResult> saveJsonAs(
  BuildContext context,
  String json,
  String name, {
  required String typeLabel,
}) async {
  final bytes = Uint8List.fromList(utf8.encode(json));
  final file = XFile.fromData(
    bytes,
    mimeType: 'application/json',
    name: name,
  );

  if (kIsWeb) {
    await file.saveTo(name);
    return SaveResult.downloaded(name);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        title: name,
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [stampBundleTypeGroup(typeLabel)],
      );
      if (location == null) return SaveResult.cancelled;
      final path = ensureJsonExtension(location.path);
      try {
        await file.saveTo(path);
        return SaveResult.saved(path);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}

/// Save-as for a plain text file, with the same platform behaviour as
/// [saveBytesAs]: a save dialog on desktop, a browser download on the web, the
/// share sheet on phones. [name] should carry `.txt`. The text is saved as
/// UTF-8.
Future<SaveResult> saveTextAs(
  BuildContext context,
  String text,
  String name, {
  required String typeLabel,
}) async {
  final bytes = Uint8List.fromList(utf8.encode(text));
  final file = XFile.fromData(
    bytes,
    mimeType: 'text/plain',
    name: name,
  );

  if (kIsWeb) {
    await file.saveTo(name);
    return SaveResult.downloaded(name);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        title: name,
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [textTypeGroup(typeLabel)],
      );
      if (location == null) return SaveResult.cancelled;
      final path = location.path.toLowerCase().endsWith('.txt')
          ? location.path
          : '${location.path}.txt';
      try {
        await file.saveTo(path);
        return SaveResult.saved(path);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}

/// Excel files (`.xlsx`), for "Export as Excel".
XTypeGroup excelTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['xlsx'],
      mimeTypes: const [_xlsxMime],
      uniformTypeIdentifiers: const ['org.openxmlformats.spreadsheetml.sheet'],
    );

const _xlsxMime =
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

/// Save-as for a Word file ([bytes] of a `.docx`), with the same platform
/// behaviour as [saveBytesAs]: a save dialog on desktop, a browser download on
/// the web, the share sheet on phones. [name] should carry `.docx`.
Future<SaveResult> saveDocxAs(
  BuildContext context,
  Uint8List bytes,
  String name, {
  required String typeLabel,
}) =>
    _saveOfficeFileAs(context, bytes, name,
        mimeType: _docxMime,
        extension: '.docx',
        typeGroup: wordTypeGroup(typeLabel));

/// Save-as for an Excel file ([bytes] of an `.xlsx`), with the same platform
/// behaviour as [saveDocxAs]. [name] should carry `.xlsx`.
Future<SaveResult> saveXlsxAs(
  BuildContext context,
  Uint8List bytes,
  String name, {
  required String typeLabel,
}) =>
    _saveOfficeFileAs(context, bytes, name,
        mimeType: _xlsxMime,
        extension: '.xlsx',
        typeGroup: excelTypeGroup(typeLabel));

/// CSV files (`.csv`), for "Export as CSV".
XTypeGroup csvTypeGroup(String label) => XTypeGroup(
      label: label,
      extensions: const ['csv'],
      mimeTypes: const ['text/csv'],
      uniformTypeIdentifiers: const ['public.comma-separated-values-text'],
    );

/// Save-as for a CSV file ([text]), with the same platform behaviour as
/// [saveXlsxAs]. [name] should carry `.csv`. The file is UTF-8 with a byte
/// order mark, so Excel reads the accented letters right.
Future<SaveResult> saveCsvAs(
  BuildContext context,
  String text,
  String name, {
  required String typeLabel,
}) =>
    _saveOfficeFileAs(
        context, Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]),
        name,
        mimeType: 'text/csv',
        extension: '.csv',
        typeGroup: csvTypeGroup(typeLabel));

Future<SaveResult> _saveOfficeFileAs(
  BuildContext context,
  Uint8List bytes,
  String name, {
  required String mimeType,
  required String extension,
  required XTypeGroup typeGroup,
}) async {
  final file = XFile.fromData(bytes, mimeType: mimeType, name: name);

  if (kIsWeb) {
    await file.saveTo(name);
    return SaveResult.downloaded(name);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        title: name,
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [typeGroup],
      );
      if (location == null) return SaveResult.cancelled;
      final path = location.path.toLowerCase().endsWith(extension)
          ? location.path
          : '${location.path}$extension';
      try {
        await file.saveTo(path);
        return SaveResult.saved(path);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}

/// Save-as for an exported FDF/XFDF/XDP file ([bytes], typed [mimeType]),
/// using the same platform behaviour as [saveBytesAs]: a save dialog on
/// desktop, a browser download on the web, the share sheet on phones. [name]
/// is the suggested filename, extension included; the desktop dialog's path
/// gets [extension] back when the user cleared it.
Future<SaveResult> saveFormDataAs(
  BuildContext context,
  Uint8List bytes,
  String name,
  String mimeType, {
  required String extension,
  required String typeLabel,
}) async {
  final file = XFile.fromData(bytes, mimeType: mimeType, name: name);

  if (kIsWeb) {
    await file.saveTo(name);
    return SaveResult.downloaded(name);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        title: name,
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [formDataTypeGroup(typeLabel)],
      );
      if (location == null) return SaveResult.cancelled;
      final path = location.path.toLowerCase().endsWith('.$extension')
          ? location.path
          : '${location.path}.$extension';
      try {
        await file.saveTo(path);
        return SaveResult.saved(path);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}

/// Save-as for a rasterized page image ([bytes], PNG or JPEG per [mimeType]),
/// using the same platform behaviour as [saveBytesAs]: a save dialog on
/// desktop, a browser download on the web, the share sheet on phones. [name]
/// is the suggested filename (with extension).
Future<SaveResult> saveImageBytesAs(
  BuildContext context,
  Uint8List bytes,
  String name,
  String mimeType, {
  required String imageLabel,
}) async {
  final file = XFile.fromData(bytes, mimeType: mimeType, name: name);

  if (kIsWeb) {
    await file.saveTo(name);
    return SaveResult.downloaded(name);
  }

  switch (defaultTargetPlatform) {
    case TargetPlatform.android || TargetPlatform.iOS:
      final box = context.findRenderObject() as RenderBox?;
      final origin =
          box == null ? null : box.localToGlobal(Offset.zero) & box.size;
      final result = await SharePlus.instance.share(ShareParams(
        files: [file],
        fileNameOverrides: [name],
        title: name,
        sharePositionOrigin: origin ?? const Rect.fromLTWH(0, 0, 1, 1),
      ));
      return _saveResultFromShare(result);
    default:
      final location = await getSaveLocation(
        suggestedName: name,
        acceptedTypeGroups: [imageTypeGroup(imageLabel)],
      );
      if (location == null) return SaveResult.cancelled;
      try {
        await file.saveTo(location.path);
        return SaveResult.saved(location.path);
      } catch (e) {
        return SaveResult.failed(e);
      }
  }
}
