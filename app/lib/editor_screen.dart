import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dart_pdf_editor/compression_worker.dart'
    show PdfCompressionCancelledException, PdfLineArtSurveyTask;
import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:dart_pdf_tabs/dart_pdf_tabs.dart';
import 'package:dart_pdf_printing/dart_pdf_printing.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker;
import 'package:pdf_cos/pdf_cos.dart' show CosPasswordException;
import 'package:pdf_document/pdf_document.dart';
import 'password_prompt.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_info.dart';
import 'app_log.dart';
import 'log_upload.dart';
import 'menu_composer.dart';
import 'menu_layout.dart';
import 'performance_screen.dart';
import 'update_details.dart';
import 'app_log_dialog.dart';
import 'app_perf.dart';
import 'autosave.dart';
import 'measure_scale_setting.dart';
import 'combine_incoming.dart';
import 'compose_sheet.dart';
import 'command_palette.dart';
import 'deferred_print.dart';
import 'deferred_print_screen.dart';
import 'deferred_print_store.dart';
import 'apply_photo_size.dart';
import 'custom_sizes.dart';
import 'devtools.dart';
import 'edit_history_keeper.dart';
import 'edit_history_store.dart';
import 'devtools_panel.dart';
import 'digital_signature.dart';
import 'doc_scan.dart';
import 'document_tab.dart';
import 'escl_scan.dart';
import 'file_io.dart';
import 'image_clipboard.dart';
import 'image_export.dart';
import 'standard_sizes.dart';
import 'strip_remove.dart';
import 'image_to_pdf.dart';
import 'convertitore_prompt.dart';
import 'office_convert.dart';
import 'image_source_picker.dart';
import 'incoming_file.dart';
import 'keyless_identity_cache.dart';
import 'keyless_signing.dart';
import 'l10n/app_l10n.dart';
import 'new_document.dart';
import 'ocr.dart';
import 'ocr_fast.dart';
import 'ocr_jobs.dart' show ocrStableKey;
import 'ocr_auto.dart';
import 'ocr_cache.dart';
import 'ocr_status_chip.dart';
import 'ocr_status_label.dart';
import 'open_error.dart';
import 'pdf_cache.dart';
import 'recent_thumbnails.dart';
import 'recents.dart';
import 'read_aloud.dart';
import 'reduce_file_size.dart';
import 'rename_document.dart';
import 'session_store.dart';
import 'update_keep_alive.dart';
import 'window_sessions.dart';
import 'tesone_bar.dart';
import 'tesone_style_strip.dart';
import 'bottom_bar.dart';
import 'bottom_bar_setting.dart';
import 'created_store.dart';
import 'file_info.dart';
import 'create_screen.dart';
import 'home_screen.dart';
import 'settings_screen.dart';
import 'tools_screen.dart';
import 'page_drag.dart';
import 'paced_read.dart';
import 'tab_drag.dart';
import 'unsaved_changes.dart';
import 'unsaved_changes_store.dart';
import 'update.dart';
import 'ipp_print.dart';
import 'mdns_printers.dart';
import 'paced_print.dart';
import 'paced_print_ui.dart';
import 'update_handoff.dart';
import 'update_install_flow.dart';
import 'save_folder.dart';
import 'page_choice.dart';
import 'page_crop.dart';
import 'page_numbers.dart';
import 'page_tiles.dart';
import 'pdf_repair.dart';
import 'comic_book.dart';
import 'epub_book.dart';
import 'markdown_book.dart';
import 'make_fillable.dart';
import 'watermark.dart';
import 'pdf_conversions.dart';
import 'photos_to_pdf_dialog.dart';
import 'photo_source_store.dart';
import 'app_menu.dart';
import 'whatsapp_send.dart';
import 'open_file_external.dart';
import 'open_with_rank.dart';
import 'token_expiry.dart';
import 'update_installer.dart';
import 'update_platform.dart';
import 'web_launch.dart';
import 'welcome_screen.dart';
import 'whats_new.dart';
import 'window_support.dart';
import 'native_window_drop_target.dart';

/// Width reserved for the app menu at the leading edge of the app bar.
const double _appMenuLeadingWidth = 60;
const double _appMenuIconSize = 24;

/// Larghezza sotto la quale l'app usa il layout "telefono" (intestazione a
/// due righe, pannello strumenti a tendina, menu a gruppi). Sul web e' 1100
/// px, cosi' una finestra Windows stretta ha lo stesso layout di Android e la
/// barra strumenti non viene piu' tagliata; piu' larga mostra i pannelli.
/// Fuori dal web resta la soglia del motore (700 px).
const double _appCompactWidth = kIsWeb ? 1100 : pdfShellCompactWidth;
const double _compactAppMenuItemHeight = 36;
const double _compactRecentMenuItemHeight = 48;
const int _maxRecentMenuItems = 8;
const int _lineArtSuggestionMinimumBytes = 256 * 1024;
const int _lineArtSuggestionMinimumStrokes = 50000;
const Duration _lineArtSuggestionDelay = Duration(seconds: 3);

DocumentTabsLabels _documentTabsLabels(BuildContext context) {
  final l10n = appL10n(context);
  return DocumentTabsLabels(
    tabs: l10n.editorTabs,
    untitled: l10n.editorUntitled,
    closeTab: l10n.editorCloseTab,
    openTab: l10n.editorOpenPdfNewTab,
    viewAllTabs: l10n.editorViewAllTabs,
    selectTabs: l10n.editorSelectTabs,
    closeSelectedTabs: l10n.editorCloseSelectedTabs,
    searchTabs: l10n.editorSearchTabs,
    clearTabSearch: l10n.editorClearTabSearch,
    noMatchingTabs: l10n.editorNoMatchingTabs,
    openCount: l10n.editorTabsOpenCount,
  );
}

const Duration _tabHoverPreviewDelay = Duration(milliseconds: 400);
const double _tabHoverPreviewWidth = 240;
const double _tabHoverPreviewHeight = 300;

String _openTraceLabel(String? value) => (value == null || value.isEmpty)
    ? '-'
    : value.replaceAll(RegExp(r'[\r\n"]+'), ' ').trim();

String _openTracePercent(int fetched, int? total) => total == null || total <= 0
    ? 'unknown'
    : (fetched * 100 / total).toStringAsFixed(1);

/// The mean time per ranged read, taken over the whole first-paint
/// [PdfDocument.openSource] call, at or under which a desktop progressive open
/// tries reading the rest before mounting a read-only preview (see
/// `_openProgressive`). The loader's own parsing is inside that time, so the
/// figure overstates the real read latency and only ever errs towards the
/// preview: a warm local disk answers each read in well under a millisecond, a
/// cloud provider fetching on demand in tens. This is a latency check only.
/// Storage with low latency but limited throughput (a network share, a USB
/// stick, a spinning disk) passes it, and is caught by the whole read's own
/// pace check ([PacedWholeRead]).
const double _directOpenMaxMeanReadMs = 3;

/// The budget for a local-looking open's whole-file read, before it falls back
/// to the preview: twice what the first-paint open took, within these bounds.
/// A read that can't keep pace with it hands over well before it runs out.
const int _directOpenMinWaitMs = 50;
const int _directOpenMaxWaitMs = 150;

/// Test seam for [_directOpenMaxMeanReadMs]; null in production. A negative
/// value keeps every open on the preview-and-swap path, and a large one takes
/// the direct read however slowly the first-paint reads came back.
@visibleForTesting
double? debugDirectOpenMaxMeanReadMs;

/// Test seam for the whole read's budget; null in production, where it is
/// derived from the first-paint open's time (see [_directOpenMinWaitMs]).
@visibleForTesting
int? debugDirectOpenWaitMs;

/// The editor's main screen: a strip of open-document tabs over the drop-in
/// [PdfEditorView] / [PdfReader] shells, which carry all the PDF chrome
/// (search, page number, panels, toolbar). The screen supplies the edit
/// sessions, file handling, recents, dirty-state, and app-side wiring.
class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.prefs,
    this.launchArgs = const [],
    this.initialDocument,
    this.updateService,
    this.updateInstaller,
    this.autoCheckUpdates = false,
    this.printDocument,
    this.digitalSignatureOptionsProvider,
    this.oidcTokenProvider,
    this.oidcSilentTokenProvider,
    this.saveDocumentAs,
    this.saveDocumentToPath,
    this.shareDocuments,
    this.compressDocument,
    this.surveyLineArt,
    this.snapshotClipboardWriter,
    this.pdfClipboardReader,
    this.imageClipboardWriter,
    this.imageClipboardReader,
    this.textClipboardReader,
    this.unsavedChangesStore,
    this.documentScanner,
    this.onNewWindow,
    this.tabDragCoordinator,
    this.initialHandoff,
    this.ownsApplicationSession = true,
    this.windowSessions,
    this.sessionSlot,
    this.onRestoreWindow,
    this.recentThumbnails,
    this.ocr,
    this.autoOcr,
    this.preloadRestoredTabs = false,
    this.openReadOnly = false,
    this.askPagesBeforeSending = false,
  });

  final PdfEditingPreferences prefs;

  /// Desktop launch arguments - a `.pdf` path here opens at startup.
  final List<String> launchArgs;

  /// An in-memory document opened in a tab at startup, regardless of
  /// platform. Used by screenshot/integration harnesses (and handy in
  /// tests) to land directly in the editor without a file picker.
  final ({Uint8List bytes, String title})? initialDocument;

  /// An update checker to use instead of the one the screen builds itself -
  /// the seam tests use to inject a fake without real network.
  final UpdateService? updateService;

  /// The in-app updater used to download and apply a newer release.
  /// Injected by tests with fake platform ops / HTTP; defaults to a real one.
  final UpdateInstaller? updateInstaller;

  /// Whether to check for a newer release on startup (and show a banner if one
  /// is found). The host (production) sets this true; it defaults to false so
  /// plain widget tests stay hermetic - no startup network traffic. The
  /// Settings panel can still check on demand regardless.
  final bool autoCheckUpdates;

  /// Se prima di condividere, mandare su WhatsApp o salvare con nome si chiede
  /// cosa mandare: tutto il documento, la pagina che si guarda o alcune pagine.
  /// L'app vera lo accende; di base e' spento, cosi' i test che condividono o
  /// salvano con nome non trovano una finestra davanti.
  final bool askPagesBeforeSending;

  /// I file si aprono in sola lettura: si scrive solo dopo la matita.
  final bool openReadOnly;

  /// Apre in secondo piano, OCR compreso, le schede ripristinate all'avvio.
  final bool preloadRestoredTabs;

  /// Override for the print action. Tests inject a fake to assert the menu and
  /// shortcut wiring without the native printer's platform channel.
  /// Production leaves this null and the screen
  /// falls back to [printPdfBytes].
  final PdfPrinter? printDocument;

  /// Overrides the certificate/key dialog used by Digitally sign. Tests and
  /// hosts with an OS keychain or HSM can supply an identity without exposing
  /// it through the app's file picker.
  final DigitalSignatureOptionsProvider? digitalSignatureOptionsProvider;

  /// Enables Sigstore/Fulcio **keyless** signing in the Digitally sign dialog.
  /// A deployment supplies this to run its OAuth sign-in and return an OIDC
  /// token; DartPDF then exchanges it with Fulcio (production HTTPS) and stamps
  /// the signature with the default TSA. Null (the default) hides the keyless
  /// option, since no OAuth client ships with the app.
  final OidcTokenProvider? oidcTokenProvider;

  /// A **silent** OIDC token source (returns a cached/refreshable token, or
  /// null when a browser sign-in would be needed). When wired, the Digitally
  /// sign dialog uses it to pre-select the keyless identity on open without
  /// ever launching sign-in as a side effect of opening.
  final OidcTokenProvider? oidcSilentTokenProvider;

  /// Overrides the Save As backend. Tests use this seam to assert that the
  /// active tab adopts the chosen file without opening platform dialogs.
  final Future<SaveResult> Function(
    BuildContext context,
    Uint8List bytes,
    String suggestedName,
  )? saveDocumentAs;

  /// Overrides in-place saving after a document has a writable origin.
  final Future<SaveResult> Function(
    Uint8List bytes,
    String path, {
    String? bookmark,
  })? saveDocumentToPath;

  /// Overrides the multi-document share/save-copies backend the tabs
  /// overview's selection uses (see [shareDocumentsAs]).
  final Future<SaveResult> Function(
    BuildContext context,
    List<SharedDocument> documents,
  )? shareDocuments;

  /// Overrides the optimizer worker for tests or a host-provided executor.
  /// Results are offered as a copy through [saveDocumentAs].
  final PdfCompressionRunner? compressDocument;

  /// Overrides the background line-art survey for tests or a host executor.
  final Future<int> Function(Uint8List bytes)? surveyLineArt;

  /// Override for writing a captured snapshot to the system clipboard. Tests
  /// inject a fake to assert the Snapshot tool's clipboard wiring without the
  /// real host clipboard channel (unavailable under
  /// flutter_test). Production leaves this null and the screen falls back to
  /// [copyPngToClipboard].
  final ImageClipboardWriter? imageClipboardWriter;

  /// Override for writing PDF + PNG representations in one clipboard item.
  final SnapshotClipboardWriter? snapshotClipboardWriter;

  /// Override for reading PDF data copied by another application.
  final PdfClipboardReader? pdfClipboardReader;

  /// Override for reading an image from the system clipboard. Tests inject a
  /// fake; production falls back to [readImageFromClipboard].
  final ImageClipboardReader? imageClipboardReader;

  /// Override for reading text from the system clipboard. Tests inject a fake;
  /// production falls back to [readTextFromClipboard] (which on the web reads
  /// through the browser Async Clipboard API instead of Flutter's unreliable
  /// `Clipboard.getData`).
  final TextClipboardReader? textClipboardReader;

  /// Overrides the crash-recovery mirror for unsaved changes. Tests inject an
  /// in-memory store to drive recovery without a real filesystem or IndexedDB;
  /// production leaves this null and the screen opens the platform store
  /// ([openUnsavedChangesStore]).
  final UnsavedChangesStore? unsavedChangesStore;

  /// Overrides the device document scanner behind "Scan to new document" and
  /// "Insert scan". Tests inject a fake that returns a known PDF so the menu
  /// wiring can run without the native ML Kit / VisionKit channels. Production
  /// leaves this null and the screen uses the platform scanner on mobile
  /// ([scanDocumentToPdf]); where scanning isn't supported the entries hide.
  final DocumentScanner? documentScanner;

  /// Opens another native editor window. A [document] moves a live tab into
  /// it; null creates an empty window. The boolean reports whether the native
  /// window was registered successfully.
  ///
  /// Null keeps all multi-window UI and shortcuts hidden. DartPDF's desktop
  /// shell supplies the native opener; embedded hosts may leave it absent.
  final bool Function(
    BuildContext context, {
    DocumentHandoff? document,
  })? onNewWindow;

  /// Process-wide native drag router. The desktop app supplies one shared
  /// instance to every native window; null keeps the single-view reorder path
  /// used by embedded hosts and widget tests.
  final TabDragCoordinator? tabDragCoordinator;

  /// A document moved from another window and opened during initialization.
  final DocumentHandoff? initialHandoff;

  /// Whether this window owns process-wide session restoration, incoming OS
  /// file events, update checks, and the application-exit confirmation.
  /// Secondary windows set this false so they cannot race or replace the
  /// primary window's state.
  final bool ownsApplicationSession;

  /// The process-wide multi-window session. When set, this window records
  /// its open documents as one window of it (so a quit with several windows
  /// open relaunches into several windows), and every window - not only the
  /// primary - keeps it current. Null keeps the single-window session, written
  /// by the [ownsApplicationSession] window only.
  final WindowSessions? windowSessions;

  /// This window's place in [windowSessions], reserved by the primary window
  /// while restoring the last session; its documents are reopened here. Null
  /// opens a fresh place at the end of the session.
  final WindowSessionSlot? sessionSlot;

  /// Opens another native window that reopens the documents of [slot] - one
  /// window of the last session. Returns whether the window was registered;
  /// when it wasn't, the primary reopens those documents itself. Null (or no
  /// [windowSessions]) restores every window's documents into this one.
  final bool Function(BuildContext context, WindowSessionSlot slot)?
      onRestoreWindow;

  /// The device-persisted first-page thumbnails shared by Recent files and
  /// the tab overview. Null builds the platform store; tests inject one.
  final RecentThumbnailCache? recentThumbnails;

  /// The on-device OCR service behind the OCR menu item and automatic OCR.
  /// Null builds the platform one; tests inject a fake so the flow runs
  /// without a downloaded model.
  final OnDeviceOcr? ocr;

  /// The "Automatically OCR scans" choice. Null uses the app-wide
  /// [AutoOcrSetting.instance]; tests inject their own.
  final AutoOcrSetting? autoOcr;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen>
    with WidgetsBindingObserver
    implements TabDragWindow, PageDropWindow {
  PdfEditingPreferences get _prefs => widget.prefs;

  /// This window's view mode (pages / reflow / page grid).
  ///
  /// The preferences are process-wide - every window shares the one instance
  /// the app owns - so reading the live mode off them made switching to the
  /// page grid in one window switch every other window with it. The mode
  /// belongs to the window: one controller per [EditorScreen], shared by all
  /// of its tabs and by its View menu, still persisting each choice as the
  /// mode the next window starts in.
  late final PdfViewModeController _viewMode =
      PdfViewModeController(preferences: _prefs);

  /// The device document scanner, or null where scanning isn't available. An
  /// injected fake wins; otherwise the platform scanner is used on mobile
  /// (and nothing on desktop/web). Drives whether the scan menu entries show.
  late final DocumentScanner? _documentScanner = widget.documentScanner ??
      (documentScanSupported ? scanDocumentToPdf : null);

  final _recents = RecentsStore();
  late final _recentThumbnails =
      widget.recentThumbnails ?? RecentThumbnailCache();
  final _session = SessionStore();

  /// This window's entry in the multi-window session, when there is one.
  late final WindowSessionSlot? _sessionSlot =
      widget.sessionSlot ?? widget.windowSessions?.open();

  Timer? _stateTimer;
  Timer? _restoreDelayTimer;
  Completer<void>? _restoreDelayCompleter;
  Timer? _lineArtSuggestionTimer;
  DocumentTab? _lineArtSurveyTab;
  PdfLineArtSurveyTask? _lineArtSurveyTask;

  /// Ogni minuto guarda se sul repo c'e' una disposizione del menu piu' nuova:
  /// il menu si aggiorna da solo, senza riaprire l'app.
  Timer? _menuSyncTimer;
  String? _lastActiveKey;
  Map<String, int> _lastPages = const {};
  Map<String, int> _pendingPages = {};
  int _pendingPageTicks = 0;

  String? _sessionKey(DocumentTab tab) {
    final path = tab.originPath;
    final key = (path != null && path.isNotEmpty) ? path : tab.cachePath;
    return (key == null || key.isEmpty) ? null : key;
  }

  /// Vero da quando il ripristino all'avvio ha rimesso sullo schermo l'ultimo
  /// documento: prima, le schede che passano attive non vanno ricordate.
  bool _activeRestored = false;

  /// Ultimo valore scritto da [_rememberActive].
  String? _rememberedActive;

  /// Scrive subito quale documento si sta guardando, cosi' resta anche se
  /// l'app viene chiusa dalle app recenti un attimo dopo.
  void _rememberActive() {
    if (!widget.ownsApplicationSession || !_activeRestored) return;
    final tab = _active;
    if (tab == null) {
      if (_tabs.isEmpty && _rememberedActive != null) {
        _rememberedActive = null;
        unawaited(_session.saveActiveDocument(null));
      }
      return;
    }
    if (_sessionKey(tab) == null) return;
    final doc = SessionDocument(
        title: tab.title,
        path: tab.originPath ?? '',
        cachePath: tab.cachePath,
        bookmark: tab.originBookmark,
        uri: tab.originUri);
    final value = '${doc.toJson()}';
    if (value == _rememberedActive) return;
    _rememberedActive = value;
    unawaited(_session.saveActiveDocument(doc));
  }

  bool _isDocument(DocumentTab tab,
          {String? path, String? cachePath, String? uri}) =>
      (uri != null && tab.originUri == uri) ||
      (path != null && path.isNotEmpty && tab.originPath == path) ||
      (cachePath != null && cachePath.isNotEmpty && tab.cachePath == cachePath);

  /// Ogni 2 secondi: avvia il tracciamento delle modifiche anche per schede
  /// aperte in modi che non passano da `_persistSession` e salva la scheda
  /// attiva se e' cambiata. La pagina in vista non si salva.
  void _tickSessionState() {
    if (!mounted || !widget.ownsApplicationSession) return;
    _autosave.syncTracking(_tabs);
    _history.syncTracking(_tabs);
    _rememberActive();
    if (!_sessionLoaded) return;
    _applyPendingPages();
    final activeTab = _active;
    final activeKey = activeTab == null ? null : _sessionKey(activeTab);
    if (activeKey != _lastActiveKey) {
      _lastActiveKey = activeKey;
      unawaited(_persistSession());
    }
    unawaited(_autoSaveQuiet());
  }

  /// Ultima lunghezza vista per scheda: il salvataggio automatico parte solo
  /// quando il documento resta fermo per due giri del timer (circa 4 secondi).
  final Map<DocumentTab, int> _autoSaveSeen = {};

  /// Schede tornate dal recupero: hanno una sola revisione ma un lavoro vero
  /// da proteggere, quindi il salvataggio automatico non le prende per
  /// "documento nuovo mai modificato" (restavano non salvate a ogni avvio).
  final Set<DocumentTab> _recoveredTabs = {};

  /// Lunghezza per cui il salvataggio automatico e' fallito: non si riprova
  /// finche' il documento non cambia.
  final Map<DocumentTab, int> _autoSaveFailed = {};

  /// Salvataggio automatico: scrive in silenzio sul file di origine (o sul
  /// file scelto su Android) ogni documento modificato che resta fermo, OCR
  /// compreso. Il file riaperto e' quindi gia' com'era, senza "non salvati"
  /// da ripristinare. Annulla e ripeti restano (vedi [EditHistoryKeeper]):
  /// annullando si arriva fino all'originale e il salvataggio successivo lo
  /// riscrive com'era.
  Future<void> _autoSaveQuiet({bool force = false}) async {
    for (final tab in List.of(_tabs)) {
      final session = tab.session;
      // un documento nuovo mai modificato non si salva
      final blankNew = tab.isUnsaved &&
          session != null &&
          session.revisionCount <= 1 &&
          !_recoveredTabs.contains(tab);
      if (session == null || !tab.isDirty || blankNew) {
        _autoSaveSeen.remove(tab);
        continue;
      }
      final length = session.bytes.length;
      if ((!force && _autoSaveSeen[tab] != length) ||
          session.hasPendingInk ||
          _savingTabs.contains(tab) ||
          tab.autoOcrRunning ||
          (!force && _autoSaveFailed[tab] == length)) {
        _autoSaveSeen[tab] = length;
        continue;
      }
      final path = tab.originPath;
      final inPlace = path != null && path.isNotEmpty && supportsInPlaceSave;
      final inPlaceUri =
          !inPlace && tab.originUri != null && supportsMobileInPlaceSave;
      if (!inPlace && !inPlaceUri) {
        // Senza file di origine (PDF arrivato da un'altra app, documento
        // nuovo): le modifiche, OCR compreso, vanno nella copia privata
        // dell'app, che l'avvio successivo riapre cosi' com'e'.
        if (!_savingTabs.add(tab)) continue;
        try {
          final key = await cacheOpenedPdf(session.bytes);
          if (!mounted) return;
          if (key != null && _tabs.contains(tab)) {
            setState(() {
              tab.cachePath = key;
              _ownSnapshot.add(tab);
              tab.markSaved(revisionLength: length);
            });
            _autoSaveSeen.remove(tab);
            unawaited(_autosave.noteSaved(tab));
            unawaited(_persistSession());
            _pruneRecentCache();
          } else {
            _autoSaveFailed[tab] = length;
          }
        } catch (error) {
          _autoSaveFailed[tab] = length;
          AppLog.instance.error('Salvataggio automatico', '$error');
        } finally {
          _savingTabs.remove(tab);
        }
        continue;
      }
      if (!_savingTabs.add(tab)) continue;
      try {
        final bytes =
            _withBakedPageColor(session.bytes, source: session.document);
        final saveToPath = widget.saveDocumentToPath ?? saveBytesToPath;
        final result = inPlace
            ? await saveToPath(bytes, path!, bookmark: tab.originBookmark)
            : await saveBytesToMobileUri(bytes, tab.originUri!,
                name: tab.title);
        if (!mounted) return;
        if (result.succeeded) {
          setState(() => tab.markSaved(revisionLength: length));
          _autoSaveSeen.remove(tab);
          unawaited(_autosave.noteSaved(tab));
          if (_tabThumbnailEntry(tab) case final entry?) {
            unawaited(_recentThumbnails.invalidate(entry));
          }
          AppLog.instance
              .ok('Salvataggio automatico', 'Salvato \"${tab.title}\"');
        } else {
          _autoSaveFailed[tab] = length;
          AppLog.instance.error('Salvataggio automatico',
              'Non riuscito su \"${tab.title}\": ${result.message}');
        }
      } catch (error) {
        _autoSaveFailed[tab] = length;
        AppLog.instance.error('Salvataggio automatico', '$error');
      } finally {
        _savingTabs.remove(tab);
      }
    }
  }

  /// Dopo il ripristino, riporta ogni scheda sull'ultima pagina in vista.
  void _applyPendingPages() {
    if (_pendingPages.isEmpty) return;
    if (++_pendingPageTicks > 40) {
      _pendingPages.clear();
      return;
    }
    for (final tab in _tabs) {
      final key = _sessionKey(tab);
      final page = key == null ? null : _pendingPages[key];
      if (page == null) continue;
      final viewer = tab.viewer;
      final session = tab.session;
      if (viewer == null || session == null) continue;
      if (page <= 0 || page >= session.document.pageCount) {
        _pendingPages.remove(key);
        continue;
      }
      _pendingPages.remove(key);
      unawaited(Future<void>(() async {
        try {
          await viewer.jumpToPage(page);
        } catch (_) {}
      }));
    }
  }

  /// Mirrors dirty documents to durable storage (a private directory on
  /// native, IndexedDB on the web) so a crash never costs unsaved work, and
  /// hands back whatever a previous run lost. See autosave.dart.
  // Salvataggio provvisorio sempre attivo: le modifiche non salvate vanno in
  // una cartella permanente dell'app (non nella cache) e si riaprono a ogni
  // chiusura/riapertura. Sopravvive a "cancella cache"; solo "cancella dati"
  // la svuota.
  late final AutosaveController _autosave = AutosaveController(
      store: widget.unsavedChangesStore ?? openUnsavedChangesStore());

  // Annulla e ripeti restano con il documento anche dopo aver chiuso l'app:
  // la cronologia si salva legata ai byte del file e si rimette alla
  // riapertura. Con un archivio di prova iniettato (test) resta spento.
  late final EditHistoryKeeper _history = EditHistoryKeeper(
      store:
          widget.unsavedChangesStore != null ? null : openEditHistoryStore());

  final _incoming = IncomingFileService();
  late final OnDeviceOcr _ocr = widget.ocr ?? OnDeviceOcr();
  late final AutoOcrSetting _autoOcr =
      widget.autoOcr ?? AutoOcrSetting.instance;
  StreamSubscription<List<IncomingFile>>? _incomingSub;
  final Object _windowCloseOwner = Object();
  DartPdfWindowCloseCoordinator? _windowCloseCoordinator;
  bool _nativeWindowCloseApproved = false;

  /// Gates session persistence until the previous session has been read back,
  /// so an early tab open (e.g. an OS file-open) doesn't clobber the stored set
  /// before [_restoreSession] has had a chance to re-open it.
  bool _sessionLoaded = false;

  /// True while [_restoreSession] is re-adding the last session's tabs, so a
  /// restored path-only tab that is briefly active mid-restore does not start
  /// opening. Only the tab active when restore finishes materializes.
  bool _restoringSession = false;

  /// The update checker, owned here unless the host injected one.
  late final UpdateService _updates = widget.updateService ??
      UpdateService(
        currentVersion: AppInfo.version,
        currentBuildCommit: AppInfo.buildCommit,
        currentBuildNumber: AppInfo.buildNumber,
        checkInterval: defaultTargetPlatform == TargetPlatform.android
            ? const Duration(hours: 6)
            : const Duration(hours: 24),
      );
  bool get _ownsUpdates => widget.updateService == null;

  /// The in-app updater that downloads and applies a newer release.
  late final UpdateInstaller _updateInstaller =
      widget.updateInstaller ?? UpdateInstaller();

  /// True once the "update available" banner has been shown this session, so a
  /// later check (or rebuild) doesn't stack a second copy.
  String? _updateBannerFor;

  /// True while a file is being dragged over the window (desktop/web).
  bool _dragging = false;

  /// Bridges that drag to the page thumbnails: while it hovers the strip or
  /// the page grid the panel marks the slot the pages would land in, and the
  /// drop inserts them there instead of asking open-or-append.
  final PdfThumbnailDropController _thumbnailDrop =
      PdfThumbnailDropController();

  /// True while the drag is over a thumbnail panel - the panel's own
  /// insertion marker says everything, so the full-window hint steps aside.
  bool _draggingOverThumbnails = false;

  final DocumentTabs<DocumentTab> _tabSet = DocumentTabs<DocumentTab>();
  List<DocumentTab> get _tabs => _tabSet.tabs;
  final Set<DocumentTab> _savingTabs = {};
  int get _activeIndex => _tabSet.activeIndex;
  set _activeIndex(int index) => _tabSet.activate(index);
  int get _restoredTabs => _tabSet.restoredCount;
  // The tab strip's context, for its on-screen geometry. Not a GlobalKey:
  // the strip lives in the app bar, which an editable document draws inside
  // the editor (one header) and any other tab in the Scaffold - switching
  // between them would reparent a keyed strip mid-frame. The newest build
  // wins; a stale (unmounted) one reads as absent.
  BuildContext? _tabStripContext;

  Widget _tabStripGeometry(Widget child) => Builder(builder: (context) {
        _tabStripContext = context;
        return child;
      });

  final _tabStripController = DocumentTabStripController();
  TabDragCoordinator? _registeredTabDragCoordinator;
  int? _nativeWindowHandle;
  OverlayEntry? _destinationTabDragOverlay;
  TabDragPreview? _destinationTabDragPreview;
  final Map<DocumentTab, String> _nativeTabDragTokens = Map.identity();
  int _nextNativeTabDragToken = 0;

  /// Whether the developer tools panel is open (F12). Over an editable
  /// document on a wide window it is one of the editor's dock panels
  /// ([PdfEditorView.extraPanels], [_devToolsPanel]), which follows this;
  /// elsewhere the app lays it out itself (see [build]).
  final _devToolsOpen = ValueNotifier<bool>(false);

  /// True while the command palette is up, so ⌘K can't stack copies.
  bool _paletteOpen = false;

  DocumentTab? get _active => _tabSet.active;

  /// Whole-app read-only toggle: swaps [PdfEditorView] for [PdfReader].
  bool _readOnlyChoice = false;

  /// Un file consegnato dal sistema (Apri con, Condividi da WhatsApp...) è
  /// stato aperto in questa sessione: il ripristino delle schede dell'ultima
  /// volta non deve più portare in primo piano un'altra scheda.
  bool _openedFromOutside = false;

  /// Letture ancora da finire all'avvio (schede di prima e file consegnati dal
  /// sistema): finche' ce ne sono non si mostra la schermata "Apri file".
  int _startupPending = 0;

  /// Lavori non urgenti (rete, pulizie, OCR): partono solo a documento
  /// aperto, uno alla volta, per non rallentare l'apertura.
  final Completer<void> _quiet = Completer<void>();
  Future<void>? _quietQueue;
  Timer? _quietTimer;
  Timer? _quietDeadline;
  Timer? _resumeTimer;

  void _releaseBackground() {
    _quietTimer?.cancel();
    _quietDeadline?.cancel();
    if (!_quiet.isCompleted) _quiet.complete();
  }

  /// Dopo l'ultima lettura: un fotogramma per disegnare, poi 250 ms.
  void _scheduleBackground() {
    if (_quiet.isCompleted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _startupPending > 0 || _quiet.isCompleted) return;
      _quietTimer?.cancel();
      _quietTimer =
          Timer(const Duration(milliseconds: 250), _releaseBackground);
    });
  }

  void _afterDocumentShown(FutureOr<void> Function() work) {
    if (!widget.preloadRestoredTabs) {
      work();
      return;
    }
    _quietQueue = (_quietQueue ?? _quiet.future).then((_) async {
      if (mounted) await work();
    }).catchError((Object e, StackTrace s) {
      AppLog.instance.error('Lavoro in background all\'avvio', e, s);
    });
  }

  /// Al rientro nell'app: prima l'eventuale file in arrivo, poi il controllo.
  void _checkUpdatesAfterResume() {
    if (!widget.preloadRestoredTabs) {
      unawaited(_updates.checkForUpdates(force: true));
      return;
    }
    _resumeTimer?.cancel();
    _resumeTimer = Timer(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      if (_incomingRunning) {
        _checkUpdatesAfterResume();
      } else {
        unawaited(_updates.checkForUpdates(force: true));
      }
    });
  }

  void _startupStep(Future<void> step) {
    if (!widget.preloadRestoredTabs) return; // solo nell'app vera
    _startupPending++;
    step.whenComplete(() {
      if (!mounted) return;
      setState(() => _startupPending--);
      if (_startupPending == 0) _scheduleBackground();
    });
  }

  /// Read-only when the user chose it, or while automatic OCR is still
  /// analysing the shown document: the tools unlock when the text layer lands.
  bool get _readOnly =>
      _readOnlyChoice ||
      _reading(_active) ||
      (_active?.autoOcrRunning ?? false);

  /// Con [EditorScreen.openReadOnly] un file aperto si legge soltanto, finche'
  /// non si preme la matita. Si decide una volta per scheda: un documento
  /// nuovo nasce con modifiche da salvare e resta modificabile.
  bool _reading(DocumentTab? tab) {
    if (!widget.openReadOnly || tab == null || tab.session == null) {
      return false;
    }
    return tab.readMode ??= !tab.isDirty;
  }
  set _readOnly(bool value) => _readOnlyChoice = value;
  bool _digitallySigning = false;

  void _onLocalAnnotationCopy() {
    if (PdfAnnotationSnapshotClipboard.instance.isNotEmpty) {
      unawaited(markLocalClipboardCopy());
    }
  }

  /// Vero mentre c'è un OCR in corso: la barra stile tesone si ridisegna
  /// quando parte e quando finisce, per mostrare o togliere l'indicatore.
  bool _ocrShown = false;

  void _onOcrStatus() {
    final running = _ocr.status.value != null;
    if (mounted && running != _ocrShown) setState(() => _ocrShown = running);
  }

  @override
  void initState() {
    unawaited(MenuLayout.load().then((layout) {
      _menuLayout = layout;
      _afterDocumentShown(_pullMenuLayout);
    }));
    super.initState();
    PdfAnnotationSnapshotClipboard.instance.addListener(_onLocalAnnotationCopy);
    BottomBarSetting.instance.load();
    BottomBarMenuButtonSetting.instance.load();
    StartHomeSetting.instance.load();
    TesoneBarSetting.instance.load();
    TesoneBarSetting.instance.addListener(_onTesoneBarChanged);
    _ocr.status.addListener(_onOcrStatus);
    pdfSearchOpen.addListener(_onSearchOpen);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(checkTokenExpiry(context));
    });
    TesoneBarChoices.instance.load();
    ShowDisabledMenuSetting.instance.load();
    ShowDisabledMenuSetting.instance.addListener(_onShowDisabledMenuChanged);
    WidgetsBinding.instance.addObserver(this);
    // Controllo ogni 2 secondi: tiene aggiornati salvataggio provvisorio,
    // scheda attiva e pagina in vista, qualunque strada abbia cambiato lo stato.
    _stateTimer =
        Timer.periodic(const Duration(seconds: 2), (_) => _tickSessionState());
    if (widget.ownsApplicationSession) {
      _menuSyncTimer = Timer.periodic(
          const Duration(minutes: 1), (_) => unawaited(_pullMenuLayout()));
    }
    if (kDevToolsEnabled) {
      HardwareKeyboard.instance.addHandler(_onGlobalKeyEvent);
    }
    _recents.load().then((_) {
      if (mounted) _afterDocumentShown(_pruneRecentCache);
    });
    unawaited(CustomSizesStore.instance.load());
    if (widget.ownsApplicationSession) {
      // One process-wide owner receives OS file-open events. Method channels
      // have one Dart handler, so letting every window register would make the
      // newest secondary window steal delivery from the primary.
      _incoming.start();
      _incomingSub = _incoming.files.listen(_onIncoming);
      _startupStep(_incoming.initialFiles().then((files) async {
        if (mounted) await _onIncoming(files);
      }));
      _openLaunchArgs();
      // PWA file-handler opens (installed web app); no-op off the web.
      startWebLaunchQueue(_onIncoming);
    }
    final doc = widget.initialDocument;
    if (doc != null) _openBytes(doc.bytes, doc.title);
    final handoff = widget.initialHandoff;
    if (handoff != null) _openHandoff(handoff);
    // Re-open the documents that were open when the app last closed, unless the
    // app was launched to open a specific file (that explicit target wins).
    unawaited(_applyMeasureScale());
    // This window takes its place in the multi-window session (if any) before
    // anything is restored, so the windows stay in the order they opened.
    _sessionSlot;
    if (widget.ownsApplicationSession) {
      final restore = _restoreSession();
      _startupStep(restore);
      unawaited(restore.then((_) {
        if (mounted) _afterDocumentShown(_recoverOcr);
      }));
    } else if (widget.sessionSlot case final slot?
        when slot.documents.isNotEmpty) {
      // One window of the last session, opened by the primary's restore.
      unawaited(_restoreWindowSession(slot.documents));
    } else if (_sessionSlot != null) {
      // Nothing to read back: record this window's documents (a tab handed
      // over from another window, above) from the start.
      _sessionLoaded = true;
      unawaited(_persistSession());
    }
    if (widget.autoCheckUpdates && _updates.supported) {
      _updates.addListener(_onUpdateStatus);
      _afterDocumentShown(_startupUpdateCheck);
    }
    if (widget.preloadRestoredTabs) {
      // Tetto massimo: un file che non si apre non blocca il resto.
      _quietDeadline = Timer(const Duration(seconds: 5), _releaseBackground);
      if (_startupPending == 0) _scheduleBackground();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTabDragRegistration(DartPdfNativeWindowScope.maybeHandleOf(context));
    final coordinator = DartPdfWindowCloseScope.maybeOf(context);
    if (identical(coordinator, _windowCloseCoordinator)) return;
    _windowCloseCoordinator?.unregister(_windowCloseOwner);
    _windowCloseCoordinator = coordinator;
    coordinator?.register(_windowCloseOwner, _requestNativeWindowClose);
  }

  @override
  void didUpdateWidget(EditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tabDragCoordinator, widget.tabDragCoordinator)) {
      _syncTabDragRegistration(_nativeWindowHandle);
    }
  }

  void _syncTabDragRegistration(int? handle) {
    final coordinator = widget.tabDragCoordinator;
    if (identical(_registeredTabDragCoordinator, coordinator) &&
        _nativeWindowHandle == handle) {
      return;
    }
    _registeredTabDragCoordinator
      ?..removeListener(_syncDestinationTabDragOverlay)
      ..unregister(this)
      ..pages.unregister(this);
    _removeDestinationTabDragOverlay();
    _registeredTabDragCoordinator = null;
    _thumbnailDrop
      ..onPageDragOutside = null
      ..onPageDropOutside = null;
    _nativeWindowHandle = handle;
    if (coordinator != null && handle != null) {
      _registeredTabDragCoordinator = coordinator;
      coordinator.register(this);
      coordinator.pages.register(this);
      coordinator.addListener(_syncDestinationTabDragOverlay);
      // a page tile dragged out of this window moves into the one under the
      // cursor (see page_drag.dart)
      _thumbnailDrop
        ..onPageDragOutside = coordinator.pages.update
        ..onPageDropOutside = (drag) => unawaited(coordinator.pages.drop(drag));
    }
  }

  @override
  bool ownsSession(PdfEditingController controller) =>
      _tabs.any((tab) => identical(tab.session, controller));

  @override
  int? pageDropIndexAt(Offset localPoint) =>
      mounted ? _thumbnailDrop.dragOver(localPoint) : null;

  @override
  void clearPageDropMarker() {
    if (mounted) _thumbnailDrop.endDrag();
  }

  @override
  bool acceptDroppedPages(Uint8List bytes, int pageCount, {int? at}) {
    if (!mounted) return false;
    final tab = _active;
    final session = tab?.session;
    if (session == null || _readOnly) {
      // nothing editable open here: the pages become a new document
      _readOnly = false;
      _addTab(DocumentTab.document(
        title: _nextUntitledTitle(),
        bytes: bytes,
        preferences: _prefs,
        initiallyDirty: true,
      ));
      return true;
    }
    final insertAt = (at ?? (tab!.viewer?.currentPage ?? -1) + 1)
        .clamp(0, session.document.pageCount)
        .toInt();
    session.insertPagesFromBytes(bytes, at: insertAt);
    _revealInsertedPage(insertAt);
    return true;
  }

  void _syncDestinationTabDragOverlay() {
    if (!mounted) return;
    final preview = _registeredTabDragCoordinator?.preview;
    final show = preview?.isOverTabStrip == true &&
        preview?.targetWindowHandle == _nativeWindowHandle &&
        preview?.localPoint != null &&
        !_tabs.contains(preview?.tab);
    if (!show) {
      _removeDestinationTabDragOverlay();
      return;
    }

    _destinationTabDragPreview = preview;
    final existingEntry = _destinationTabDragOverlay;
    if (existingEntry != null) {
      existingEntry.markNeedsBuild();
      return;
    }
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final entry = OverlayEntry(
      builder: (overlayContext) {
        final current = _destinationTabDragPreview;
        final point = current?.localPoint;
        if (current == null || point == null) return const SizedBox.shrink();
        final size = MediaQuery.sizeOf(overlayContext);
        const cardWidth = 280.0;
        const estimatedHeight = 64.0;
        final left = (point.dx + 12)
            .clamp(8.0, math.max(8.0, size.width - cardWidth - 8))
            .toDouble();
        final top = (point.dy + 12)
            .clamp(8.0, math.max(8.0, size.height - estimatedHeight - 8))
            .toDouble();
        return Positioned(
          left: left,
          top: top,
          child: IgnorePointer(
            child: _buildTabDragFeedback(
              overlayContext,
              current.tab,
              overStrip: true,
              movingToAnotherWindow: true,
              key: const ValueKey('tab-drag-destination-feedback'),
            ),
          ),
        );
      },
    );
    _destinationTabDragOverlay = entry;
    overlay.insert(entry);
  }

  void _removeDestinationTabDragOverlay() {
    _destinationTabDragPreview = null;
    final entry = _destinationTabDragOverlay;
    if (entry == null) return;
    _destinationTabDragOverlay = null;
    entry.remove();
    entry.dispose();
  }

  /// Runs the one-shot startup update check. When we built the service
  /// ourselves it may have captured the compile-time version fallback, so
  /// refresh it from the loaded package metadata before comparing.
  Future<void> _startupUpdateCheck() async {
    if (_ownsUpdates) {
      await AppInfo.load();
      _updates.currentVersion = AppInfo.version;
      _updates.currentBuildNumber = AppInfo.buildNumber;
    }
    if (!mounted) return;
    await _updates.ready;
    if (!mounted || !_updates.autoCheckAllowed(resume: false)) return;
    await _updates.checkForUpdates(force: true);
  }

  /// Asks, with a popup, whether to download a newer release found by the
  /// automatic check. "Later" is remembered for that release: no more popups,
  /// but a banner stays up (on this and every later open) until the update is
  /// installed or a newer release appears, which asks again.
  void _onUpdateStatus() {
    if (!mounted || !_updates.updateAvailable || _updates.isVersionSkipped) {
      return;
    }
    final release = _updates.latest!;
    unawaited(_checkFailedUpdateHandoff());
    _prefetchUpdate();
    if (_updateBannerFor == release.identity) return;
    _updateBannerFor = release.identity;
    // Rimandato: niente striscia in alto. Si cerca in Impostazioni.
    if (_updates.isDismissed) return;
    final l10n = appL10n(context);
    // Le modifiche di ogni build che si salta e i pezzi da scaricare si
    // leggono dalla release mentre la finestra e' gia' aperta.
    final details = loadUpdateDetails(
      release,
      installedBuild: int.tryParse(AppInfo.buildNumber.trim()) ?? 0,
    );
    unawaited(showPdfDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('update-available-dialog'),
        icon: const Icon(Icons.system_update_alt),
        // Versione nuova e versione installata, cosi' si vede da dove si parte.
        content: FutureBuilder<UpdateDetails>(
          future: details,
          builder: (context, snapshot) => _UpdateDialogBody(
            headline: l10n.settingsUpdateAvailable(
                release.displayVersion, AppInfo.displayVersion),
            summary: release.updateSummary,
            details: snapshot.data,
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('update-dialog-later'),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(_updates.dismiss());
            },
            child: Text(l10n.editorUpdateLater),
          ),
          TextButton(
            key: const ValueKey('update-dialog-skip'),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(_updates.skipVersion());
            },
            child: Text(l10n.updateSkipVersion),
          ),
          FilledButton(
            key: const ValueKey('update-dialog-download'),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(_installUpdateAsking());
            },
            child: Text(_canInstallUpdate
                ? l10n.updateInstallNow
                : l10n.editorDownload),
          ),
        ],
      ),
    ));
  }

  String? _prefetchedFor;

  bool _handoffBusy = false;

  /// Android non dice se un'installazione consegnata e' riuscita ("App non
  /// installata" lo scrive il sistema): lo si capisce dalla versione in uso. Se
  /// non e' cambiata l'app si svuota da sola la cache dell'aggiornamento e lo
  /// riscarica da zero; dalla seconda volta di fila compare anche il pulsante
  /// "Scarica di nuovo".
  Future<void> _checkFailedUpdateHandoff() async {
    if (defaultTargetPlatform != TargetPlatform.android || _handoffBusy) return;
    _handoffBusy = true;
    try {
      final check = await UpdateHandoff.check(
          currentBuild: int.tryParse(AppInfo.buildNumber) ?? 0);
      if (check.result == HandoffResult.installed) {
        final removed = await _updateInstaller.clearCache();
        AppLog.instance.ok('Aggiornamenti',
            'Aggiornamento alla build ${check.targetBuild} installato; tolti $removed file della cache');
        return;
      }
      if (check.result != HandoffResult.failed) return;
      AppLog.instance.info(
          'Aggiornamenti',
          'L\'installazione della build ${check.targetBuild} non e\' andata a '
              'buon fine (in uso la ${AppInfo.buildNumber}, tentativo '
              '${check.failures}): svuoto la cache dell\'aggiornamento e riparto da zero');
      final removed = await _updateInstaller.clearCache();
      AppLog.instance.info('Aggiornamenti', 'Cache svuotata: $removed file tolti');
      _prefetchedFor = null;
      if (!mounted) return;
      _prefetchUpdate();
      if (check.failures >= 2) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          key: const ValueKey('update-failed-again'),
          duration: const Duration(seconds: 20),
          content: const Text(
              'L\'aggiornamento non si e\' installato. Puoi scaricarlo di nuovo.'),
          action: SnackBarAction(
            label: 'Scarica di nuovo',
            onPressed: () => unawaited(_redownloadUpdate()),
          ),
        ));
      }
    } finally {
      _handoffBusy = false;
    }
  }

  /// "Scarica di nuovo": svuota la cache dell'aggiornamento e lo scarica e
  /// installa da zero.
  Future<void> _redownloadUpdate() async {
    final removed = await _updateInstaller.clearCache();
    AppLog.instance.info(
        'Aggiornamenti', 'Scarica di nuovo: cache svuotata ($removed file)');
    _prefetchedFor = null;
    if (!mounted) return;
    await _installUpdateAsking();
  }

  /// Android: appena si trova una versione nuova la scarica da sola, anche se
  /// si passa ad altre app (riprende da dove era arrivata). Finito, avvisa
  /// che e' pronta: un tocco e parte l'installazione.
  void _prefetchUpdate() {
    final release = _updates.latest;
    final url = _updates.downloadUrl;
    final name = _updates.downloadAssetName;
    if (release == null || url == null || name == null) return;
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final identity = release.identity;
    if (_prefetchedFor == identity) return;
    _prefetchedFor = identity;
    unawaited(() async {
      try {
        if (await _updateInstaller.isDownloaded(
            assetName: name,
            expectedSize: _updates.downloadAssetSize,
            version: identity,
            fullIsCurrent: release.fullApkIsCurrent)) {
          return;
        }
        UpdateKeepAlive.start();
        final ready = await _updateInstaller.prefetch(
          url: url,
          assetName: name,
          expectedSize: _updates.downloadAssetSize,
          version: identity,
          fullIsCurrent: release.fullApkIsCurrent,
          onProgress: (received, total) => UpdateKeepAlive.progress(
              total != null && total > 0 ? received / total : null),
        ).whenComplete(UpdateKeepAlive.stop);
        // Niente da scaricare su questa piattaforma o con questi dati: non
        // si annuncia un aggiornamento "pronto" che non c'e'.
        if (!ready) return;
        AppLog.instance.ok('Aggiornamenti',
            'Aggiornamento ${release.displayVersion} scaricato in background');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          key: const ValueKey('update-ready'),
          duration: const Duration(seconds: 12),
          content:
              Text('Aggiornamento ${release.displayVersion} pronto da installare'),
          action: SnackBarAction(
            label: 'Installa',
            onPressed: () => unawaited(_installUpdateAsking()),
          ),
        ));
      } catch (e) {
        // si riprova alla prossima verifica
        _prefetchedFor = null;
        AppLog.instance.info(
            'Aggiornamenti', 'Download in background non finito: $e');
      }
    }());
  }

  /// Prima di installare un aggiornamento salva da solo i documenti con
  /// modifiche; chiede solo per quelli che non si sono potuti salvare.
  /// Salva: salva e dopo l'aggiornamento si riapre con le modifiche.
  /// Non salvare: si riapre com'e' sul disco, senza le modifiche. Il documento
  /// che si stava guardando si riapre comunque (vedi la sessione).
  Future<void> _installUpdateAsking() async {
    // Salvataggio automatico subito, senza aspettare: la domanda sotto
    // compare solo se qualche documento non si e' potuto salvare.
    await _autoSaveQuiet(force: true);
    if (!mounted) return;
    final dirtyTabs = _tabs
        .where((t) =>
            t.isDirty &&
            !(t.isUnsaved && (t.session?.revisionCount ?? 0) <= 1))
        .toList();
    if (dirtyTabs.isNotEmpty) {
      final it = Localizations.localeOf(context).languageCode == 'it';
      final choice = await showPdfDialog<int>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: Text(it ? 'Salvare le modifiche?' : 'Save changes?'),
          content: Text(it
              ? 'Prima di aggiornare: vuoi salvare le modifiche ai documenti aperti? '
                  'Dopo l\'aggiornamento il documento si riapre: con le modifiche se salvi, '
                  'senza se non salvi.'
              : 'Before updating: save the changes to your open documents? '
                  'The document reopens after the update, with the changes if you '
                  'save and without them if you don\'t.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(0),
              child: Text(it ? 'Annulla' : 'Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(1),
              child: Text(it ? 'Non salvare' : 'Don\'t save'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(2),
              child: Text(it ? 'Salva' : 'Save'),
            ),
          ],
        ),
      );
      if (choice == null || choice == 0 || !mounted) return;
      if (choice == 2) {
        for (final tab in dirtyTabs) {
          await _save(tab);
          if (!mounted) return;
          // salvataggio annullato o fallito: non si aggiorna
          if (tab.isDirty) return;
        }
      }
    }
    // Qualunque sia la scelta (anche "Non salvare"), i documenti aperti
    // restano nei recenti: prima di installare si aggiunge quello che manca e si
    // aspetta che la scrittura su disco sia finita. L'ora dell'ultima apertura
    // non si tocca: aggiornare l'app non vuol dire aprire i file.
    await _recents.load();
    for (final tab in _tabs.reversed) {
      final path = tab.originPath;
      final cachePath = tab.cachePath;
      final hasSource = (path != null && path.isNotEmpty) ||
          (cachePath != null && cachePath.isNotEmpty) ||
          tab.originBookmark != null;
      if (!hasSource) continue;
      await _recents.add(
        title: tab.title,
        path: path,
        cachePath: cachePath,
        bookmark: tab.originBookmark,
        uri: tab.originUri,
        onlyIfMissing: true,
      );
    }
    if (!mounted) return;
    // Memorizza i documenti aperti e quello che si sta guardando, cosi'
    // l'app li riapre dopo l'aggiornamento.
    await _persistSession();
    if (!mounted) return;
    await startUpdateInstall(
      context,
      updates: _updates,
      installer: _updateInstaller,
    );
  }

  bool get _canInstallUpdate =>
      _updates.downloadAssetName != null &&
      _updateInstaller.modeFor(_updates.downloadAssetName) !=
          UpdateApplyMode.unsupported;

  /// Opens the `.pdf`s passed on the command line - how Linux delivers a file
  /// association / "open with" at cold start (the other runners answer
  /// `getInitialFiles` instead; Windows does so from its own command line, so
  /// that the files other launches forward during startup join the batch).
  /// Several form one batch, which offers to combine them.
  ///
  /// `--combine` (the file manager's "Combine with DartPDF" entry) marks them
  /// to combine.
  void _openLaunchArgs() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.linux) return;
    final combine = widget.launchArgs.contains('--combine');
    _openIncomingBatch([
      for (final arg in widget.launchArgs)
        if (arg.toLowerCase().endsWith('.pdf'))
          IncomingFile(
            name: arg.split(RegExp(r'[/\\]')).last,
            path: arg,
            combine: combine,
          ),
    ]);
  }

  @override
  void dispose() {
    TesoneBarSetting.instance.removeListener(_onTesoneBarChanged);
    ShowDisabledMenuSetting.instance.removeListener(_onShowDisabledMenuChanged);
    _devToolsOpen.dispose();
    PdfAnnotationSnapshotClipboard.instance
        .removeListener(_onLocalAnnotationCopy);
    _registeredTabDragCoordinator
      ?..removeListener(_syncDestinationTabDragOverlay)
      ..unregister(this)
      ..pages.unregister(this);
    _removeDestinationTabDragOverlay();
    _tabStripController.dispose();
    _windowCloseCoordinator?.unregister(_windowCloseOwner);
    // Torn down without the user closing it (the app is exiting): its
    // documents stay in the session for the next launch.
    _sessionSlot?.detach();
    WidgetsBinding.instance.removeObserver(this);
    if (kDevToolsEnabled) {
      HardwareKeyboard.instance.removeHandler(_onGlobalKeyEvent);
    }
    _incomingSub?.cancel();
    _quietTimer?.cancel();
    _quietDeadline?.cancel();
    _resumeTimer?.cancel();
    _incoming.dispose();
    pdfSearchOpen.removeListener(_onSearchOpen);
    if (widget.ocr == null) _ocr.dispose();
    // Detaches only - the mirrored records stay, so an editor torn down with
    // dirty tabs (a crash, a forced quit) can still hand the work back.
    _prefs.removeListener(_onPrefsForMeasureScale);
    _stateTimer?.cancel();
    _menuSyncTimer?.cancel();
    _cancelLineArtSuggestion(retry: false);
    _cancelRestoreDelay();
    _autosave.dispose();
    _history.dispose();
    unawaited(ReadAloud.instance.stop());
    _tabSet.dispose();
    _recents.dispose();
    if (widget.recentThumbnails == null) _recentThumbnails.dispose();
    _viewMode.dispose();
    _thumbnailDrop.dispose();
    _updates.removeListener(_onUpdateStatus);
    if (_ownsUpdates) _updates.dispose();
    super.dispose();
  }

  /// Blocks app exit while any document has unsaved changes, offering to
  /// discard. On platforms that don't ask (mobile/web) this is a no-op.
  @override
  Future<ui.AppExitResponse> didRequestAppExit() async {
    if (_nativeWindowCloseApproved) return ui.AppExitResponse.exit;
    if (!widget.ownsApplicationSession) return ui.AppExitResponse.exit;
    final dirty = _tabs.where((t) => t.isDirty).length;
    if (dirty == 0) return ui.AppExitResponse.exit;
    final proceed = await _confirmDiscard(
      appL10n(context).editorUnsavedChangesCount(dirty),
    );
    if (!proceed) return ui.AppExitResponse.cancel;
    // The user was asked and chose to throw the edits away - so drop the
    // mirrored copies too, or the next launch would offer back work they
    // already declined.
    await _autosave.discardAll();
    return ui.AppExitResponse.exit;
  }

  Future<bool> _requestNativeWindowClose() async {
    final dirty = _tabs.where((tab) => tab.isDirty).length;
    if (dirty > 0) {
      final proceed = await _confirmDiscard(
        appL10n(context).editorUnsavedChangesCount(dirty),
      );
      if (!proceed || !mounted) return false;
      await _autosave.discardAll();
    }
    _nativeWindowCloseApproved = true;
    // Closing one window of several forgets it; the last one stays in the
    // session so the next launch resumes it.
    _sessionSlot?.close();
    return true;
  }

  /// Mirrors pending edits when the app leaves the foreground. On mobile and
  /// the web this can be the last callback we get before the process is
  /// reclaimed, so it writes now rather than waiting out the debounce.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed && widget.ownsApplicationSession) {
      _recoverOcr();
      // Un cambio al menu fatto su un altro dispositivo arriva qui senza
      // riaprire l'app (al massimo ogni 30 secondi).
      final lastPull = _lastMenuPull;
      if (lastPull == null ||
          DateTime.now().difference(lastPull) > const Duration(seconds: 30)) {
        unawaited(_pullMenuLayout());
      }
      unawaited(_checkFailedUpdateHandoff());
      if (defaultTargetPlatform == TargetPlatform.android &&
          _updates.autoCheckAllowed(resume: true)) {
        _checkUpdatesAfterResume();
      }
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      // Il testo ancora aperto in una casella non e' nel documento: lo si
      // conferma prima, cosi' finisce nel file provvisorio e sopravvive alla
      // chiusura dell'app (anche forzata o dalle app recenti).
      if (state == AppLifecycleState.hidden ||
          state == AppLifecycleState.paused) {
        for (final tab in _tabs) {
          tab.session?.commitPendingTextEdit();
        }
      }
      _tickSessionState();
      unawaited(_autosave.flushPending());
      unawaited(_history.flushPending());
      unawaited(_refreshSnapshots());
    }
  }

  /// Con la scala Automatica (1 cm sul foglio = 1 cm reale) la scala dello
  /// strumento Misura viene impostata da qui; se poi se ne sceglie un'altra
  /// nello strumento, l'impostazione passa a Personalizzata.
  Future<void> _applyMeasureScale() async {
    await _prefs.ready;
    await MeasureScaleSetting.instance.load();
    if (!mounted) return;
    if (MeasureScaleSetting.instance.value) {
      _prefs.measurementScale = MeasureScaleSetting.autoScale;
    }
    _prefs.addListener(_onPrefsForMeasureScale);
  }

  void _onPrefsForMeasureScale() {
    final setting = MeasureScaleSetting.instance;
    final scale = _prefs.measurementScale;
    if (setting.value &&
        scale != null &&
        scale.encode() != MeasureScaleSetting.autoScale.encode()) {
      unawaited(setting.save(false));
    }
  }

  // --- session restore -----------------------------------------------------

  /// True when the app was launched to open a specific document (a screenshot/
  /// test harness document, or a `.pdf` passed on the command line). In that
  /// case the explicit target wins and we don't also restore the last session.
  bool get _hasExplicitLaunchTarget =>
      widget.initialDocument != null ||
      widget.initialHandoff != null ||
      (!kIsWeb &&
          widget.launchArgs.any((a) => a.toLowerCase().endsWith('.pdf')));

  /// Re-opens the file-backed documents that were open when the app last closed.
  /// Runs once at startup, then enables session persistence so this run's open
  /// set is captured for next time. Documents whose file has since moved or been
  /// deleted are dropped with a warning toast rather than an error tab, and the
  /// rest of the session restores without waiting on them.
  Future<void> _restoreSession() async {
    // Unsaved work comes back first, so a document recovered with its edits
    // wins over the same file restored flat from disk below (the loop skips
    // paths already open).
    // Letto prima di tutto il resto: e' il documento da rimettere davanti.
    final remembered = await _session.loadActiveDocument();
    // Gli elenchi si leggono prima del recupero: tra il recupero e le schede
    // non deve passare a video un altro file.
    final stored = await _session.load();
    // La pagina e la posizione non si salvano piu' su disco: dopo la chiusura
    // dell'app la scheda si apre centrata. Si cancella quella vecchia.
    _pendingPages = {};
    _lastPages = const {};
    if (_session.pages.isNotEmpty) unawaited(_session.savePages(const {}));
    final sessions = widget.windowSessions;
    final windows = sessions != null ? await sessions.load() : [stored];
    if (!mounted) return;
    await _recoverUnsavedChanges();
    final documents = [...?windows.firstOrNull];
    if (mounted && !_hasExplicitLaunchTarget) {
      // Every other window of the last session reopens as its own window, in
      // order. One that can't be created brings its documents here instead.
      for (final other in windows.skip(1)) {
        if (other.isEmpty) continue;
        final slot = sessions?.open(documents: other);
        final open = widget.onRestoreWindow;
        if (slot == null || open == null || !open(context, slot)) {
          slot?.discard();
          documents.addAll(other);
        }
      }
      var wanted = _session.activeIndex;
      if (remembered != null) {
        bool same(SessionDocument d) =>
            (remembered.uri != null && d.uri == remembered.uri) ||
            (remembered.path.isNotEmpty && d.path == remembered.path) ||
            (remembered.cachePath != null &&
                d.cachePath == remembered.cachePath);
        var at = documents.indexWhere(same);
        // Aperto un attimo prima della chiusura e non ancora nell'elenco.
        if (at < 0 && !windows.any((w) => w.any(same))) {
          documents.add(remembered);
          at = documents.length - 1;
        }
        if (at >= 0) wanted = at;
      }
      await _reopenSessionDocuments(documents, eagerIndex: wanted);
      if (!mounted) return;
      // Torna al documento che si stava guardando.
      // ...ma non se nel frattempo è stato aperto un file da un'altra app: è
      // quello che l'utente vuole vedere.
      if (!_openedFromOutside && wanted >= 0 && wanted < documents.length) {
        final target = documents[wanted];
        var at = _tabs.indexWhere((t) => _isDocument(t,
            path: target.path,
            cachePath: target.cachePath,
            uri: target.uri));
        if (at < 0) {
          final title = documents[wanted].title;
          at = _tabs.indexWhere((t) => t.title == title);
        }
        if (at >= 0 && mounted) setState(() => _activeIndex = at);
      }
      // Let the tab left active materialize now that restore is done.
      if (mounted) setState(() {});
    }
    if (mounted) {
      setState(() => _sessionLoaded = true);
    } else {
      _sessionLoaded = true;
    }
    sessions?.markLoaded();
    _activeRestored = true;
    unawaited(_persistSession());
  }

  /// Reopens one window of the last session in this (secondary) window, then
  /// starts recording it.
  Future<void> _restoreWindowSession(List<SessionDocument> documents) async {
    await _reopenSessionDocuments(documents);
    if (!mounted) return;
    setState(() => _sessionLoaded = true);
    unawaited(_persistSession());
  }

  /// Re-adds [documents] as tabs, skipping any already open. Documents whose
  /// file has since moved or been deleted are dropped with a warning toast
  /// rather than an error tab, and the rest restore without waiting on them.
  ///
  /// Si aspetta solo il documento che l'utente guardava ([eagerIndex], se no
  /// l'ultimo): gli altri hanno la loro scheda subito, ma si leggono e si aprono
  /// dopo, in secondo piano ([_finishRestoreInBackground]). Cosi' l'avvio non
  /// aspetta la lettura di tutti i file.
  Future<void> _reopenSessionDocuments(List<SessionDocument> documents,
      {int? eagerIndex}) async {
    if (!mounted) return;
    final eager =
        (eagerIndex != null && eagerIndex >= 0 && eagerIndex < documents.length)
            ? eagerIndex
            : documents.length - 1;
    // Suppress lazy materialization while restoring: each tab is briefly the
    // active one as it is added, and we don't want every restored file to
    // start opening. Only the tab left active when restore finishes should
    // materialize (see _buildBody / _materializeDeferredPath).
    _restoringSession = true;
    final unavailable = <String>[];
    // Il documento da guardare si aspetta solo dopo aver messo tutte le
    // schede: cosi' a video non passa nessun altro file.
    Future<bool>? eagerRead;
    try {
      for (var i = 0; i < documents.length; i++) {
        final doc = documents[i];
        // Skip anything already open (e.g. an OS file-open that arrived first).
        final key = doc.readPath;
        if (key != null &&
            _tabs.any((t) => t.originPath == key || t.cachePath == key)) {
          continue;
        }
        final read = _reopenSessionDocument(doc, eager: i == eager);
        if (i == eager) {
          eagerRead = read;
        } else if (!await read) {
          unavailable.add(doc.title);
        }
        if (!mounted) return;
      }
      if (eager >= 0 && !_openedFromOutside) {
        final target = documents[eager];
        final at = _tabs.indexWhere((t) => _isDocument(t,
            path: target.path,
            cachePath: target.cachePath,
            uri: target.uri));
        if (at >= 0) setState(() => _activeIndex = at);
      }
      if (eagerRead != null && !await eagerRead) {
        unavailable.add(documents[eager].title);
      }
      if (!mounted) return;
    } finally {
      _restoringSession = false;
    }
    if (unavailable.isNotEmpty) _warnFilesUnavailable(unavailable);
    unawaited(_finishRestoreInBackground());
  }

  /// Letture dei documenti ripristinati che aspettano il secondo piano, con il
  /// titolo per avvisare se il file non c'e' piu'.
  final List<MapEntry<String, Future<bool> Function()>> _backgroundRestore = [];

  /// Secondo piano dell'avvio: legge i byte dei documenti rimasti, ma non li
  /// apre: all'avvio si apre solo la scheda attiva, alla pagina dove si era.
  /// Le altre si aprono quando le scegli dall'elenco, e li' il testo OCR gia'
  /// letto si rimette dalla memoria ([_maybeAutoOcr], [_applyCachedOcr]).
  Future<void> _finishRestoreInBackground() async {
    final queue = List.of(_backgroundRestore);
    _backgroundRestore.clear();
    AppDevTools.instance.addLog(
        'open-trace: background restore queued ${queue.length} file reads');
    final unavailable = <String>[];
    for (final entry in queue) {
      await _waitForRestore(const Duration(milliseconds: 30));
      if (!mounted) return;
      final opened = await entry.value();
      AppDevTools.instance.addLog(
          'open-trace: background restore ${opened ? "read" : "could not read"} '
          '"${entry.key}"');
      if (!opened) unavailable.add(entry.key);
    }
    if (unavailable.isNotEmpty) _warnFilesUnavailable(unavailable);
    AppDevTools.instance.addLog(
        'open-trace: background restore now has ${_tabs.length} tabs; '
        '${_tabs.where((tab) => tab.isDeferred || tab.isDeferredPath).length} '
        'need materialization');
    if (widget.preloadRestoredTabs) await _preloadRestoredTabs();
  }

  /// Apre in secondo piano, una alla volta, le schede ripristinate e ne
  /// prepara il testo OCR: quando si scelgono sono gia' pronte.
  Future<void> _preloadRestoredTabs() async {
    final restored = <DocumentTab>[];
    for (final tab in List.of(_tabs)) {
      if (!tab.isDeferred && !tab.isDeferredPath) continue;
      await _waitForRestore(const Duration(milliseconds: 300));
      if (!mounted) return;
      final built = await _buildInBackground(tab);
      if (!mounted) return;
      if (built != null) restored.add(built);
    }
    for (final tab in restored) {
      await _preloadOcr(tab);
      if (!mounted) return;
    }
  }

  /// Costruisce la sessione di [tab] senza mostrarla. Null se nel frattempo la
  /// scheda e' stata scelta o chiusa, o se va aperta a video (PDF protetto o
  /// non leggibile): allora resta com'e'.
  Future<DocumentTab?> _buildInBackground(DocumentTab tab) async {
    bool waiting() => _tabs.contains(tab) && !tab.materializing;
    if (!waiting()) return null;
    try {
      final path = tab.originPath;
      final bytes = tab.deferredBytes ??
          (path == null
              ? null
              : await readPdfAtPath(path, bookmark: tab.originBookmark));
      if (bytes == null || !mounted || !waiting()) return null;
      final built = DocumentTab.document(
        title: tab.title,
        bytes: bytes,
        preferences: _prefs,
        originPath: tab.originPath,
        originBookmark: tab.originBookmark,
        cachePath: tab.cachePath,
      )..originUri = tab.originUri;
      // Un PDF protetto si riscrive senza protezione: solo se lo si apre.
      if (built.isDirty) {
        built.dispose();
        return null;
      }
      built.lastModified = tab.lastModified;
      setState(() => _tabSet.replace(tab, built));
      unawaited(_persistSession());
      return built;
    } catch (e) {
      AppDevTools.instance.addLog(
          'background open of "${tab.title}" skipped: $e',
          level: DevLogLevel.error);
      return null;
    }
  }

  /// La X dell'OCR: si sceglie se andare lenti, veloci o fermarsi.
  Future<void> _onOcrCancel() async {
    if (!FastOcr.isSupported) return _ocr.cancel();
    final fast = FastOcr.selected;
    final choice = await showPdfDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('OCR ${fast ? 'veloce' : 'lento'} in corso'),
        children: [
          for (final (id, label) in [
            ('slow', fast ? '🟩 Passa a lento' : '🟩 Continua lento'),
            ('fast', fast ? '🟥 Continua veloce' : '🟥 Passa a veloce'),
            ('stop', 'Annulla OCR'),
          ])
            SimpleDialogOption(
              key: ValueKey('ocr-choice-$id'),
              onPressed: () => Navigator.of(dialogContext).pop(id),
              child: Text(label),
            ),
        ],
      ),
    );
    if (choice == 'stop') {
      _ocr.cancel();
    } else if (choice != null && (choice == 'fast') != fast) {
      _ocr.switchMode(fast: choice == 'fast');
    }
  }

  Future<void> _preloadOcr(DocumentTab tab) async {
    final controller = tab.session;
    if (controller == null || _readOnlyChoice || !OnDeviceOcr.isSupported) return;
    await _autoOcr.load();
    if (!mounted || !_autoOcr.value) return;
    while (_ocr.isBusy) {
      await _waitForRestore(const Duration(milliseconds: 500));
      if (!mounted) return;
    }
    if (!_tabs.contains(tab) ||
        tab.session != controller ||
        tab.autoOcrChecked) {
      return;
    }
    tab.autoOcrChecked = true;
    if (!documentNeedsOcr(controller.document)) return;
    if (await _applyCachedOcr(tab, controller) || !mounted) return;
    // Senza modello scaricato comparirebbe la richiesta: si fa quando si apre.
    if (!await _ocr.isModelReady() || !mounted || _ocr.isBusy) {
      tab.autoOcrChecked = false;
      return;
    }
    await _runAutoOcr(tab, controller, quiet: true);
    if (!mounted) return;
    if (_active case final active?) _maybeAutoOcr(active);
  }

  Future<void> _waitForRestore(Duration duration) {
    final completer = Completer<void>();
    _restoreDelayCompleter = completer;
    _restoreDelayTimer = Timer(duration, () {
      _restoreDelayTimer = null;
      if (identical(_restoreDelayCompleter, completer)) {
        _restoreDelayCompleter = null;
      }
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  void _cancelRestoreDelay() {
    _restoreDelayTimer?.cancel();
    _restoreDelayTimer = null;
    final completer = _restoreDelayCompleter;
    _restoreDelayCompleter = null;
    if (completer != null && !completer.isCompleted) completer.complete();
  }

  /// Re-opens the documents that had unsaved edits when the app last went
  /// away, at the revision they were on.
  ///
  /// The mirror holds a record only while a document has unsaved work (saving
  /// or closing drops it), so anything here is by construction work a previous
  /// run lost - to a crash, an OOM kill, or a browser tab closed out from under
  /// us. Each comes back as a normal editable tab that is still dirty and still
  /// points at its original save destination, so the user finishes the save
  /// they were interrupted in.
  ///
  /// What is *not* recovered is the undo stack: the mirrored bytes are one flat
  /// chain of incremental updates, so the recovered document opens as a single
  /// revision. The edits survive; the history behind them does not.
  Future<void> _recoverUnsavedChanges() async {
    if (!_autosave.enabled) return;
    final recovered = await _autosave.recover();
    if (!mounted) return;
    var adopted = 0;
    for (final doc in recovered) {
      final record = doc.record;
      // un documento nuovo rimasto vuoto non si recupera: sarebbe una pagina
      // bianca a ogni avvio (la copia viene eliminata qui sotto)
      if (record.savedLength < 0 &&
          record.originPath.isEmpty &&
          record.cachePath == null &&
          doc.bytes.length < 2000) {
        continue;
      }
      // Gia' com'e' sul file o nella copia dell'app (il salvataggio automatico
      // scrive subito): non c'e' niente da recuperare, e non si apre una
      // scheda per questo. Il registro si elimina qui sotto.
      if (record.savedLength == doc.bytes.length) continue;
      adopted++;
      final cachePath = record.cachePath;
      final liveCachePath =
          cachePath == null ? null : await resolveCachedPdfKey(cachePath);
      if (!mounted) return;
      final tab = DocumentTab.document(
        title: record.title,
        bytes: doc.bytes,
        preferences: _prefs,
        originPath: record.originPath.isEmpty ? null : record.originPath,
        originBookmark: record.originBookmark,
        cachePath: liveCachePath ?? cachePath,
        // Comes back dirty exactly as it was: the baseline is what had been
        // written to the real destination, not the revision we recovered.
        savedLength: record.savedLength,
      );
      // Adopt the existing record *before* the tab is tracked by the usual
      // open path, so continued editing appends to it instead of mirroring the
      // whole document again under a fresh id.
      _autosave.track(tab, recovered: record);
      _recoveredTabs.add(tab);
      // in fondo, senza prendere il posto dell'ultimo documento guardato
      _addTab(tab, restored: true, background: _tabs.isNotEmpty);
    }
    // Anything nothing adopted (bytes gone, a record we couldn't read) would
    // otherwise be offered back on every launch forever.
    await _autosave.pruneAfterRecovery();
    if (adopted == 0 || !mounted) return;
    final count = adopted;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _toast(appL10n(context).editorRecoveredUnsavedChanges(count));
      }
    });
  }

  /// Warns (without blocking anything) that the documents named by [titles]
  /// could not be reopened because their file is gone - moved, renamed or
  /// deleted since it was opened. Deferred a frame so it lands on a mounted
  /// scaffold during startup restore.
  void _warnFilesUnavailable(List<String> titles) {
    if (titles.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _toast(
        appL10n(context).editorReopenFilesUnavailable(
            titles.length, pdfDisplayName(titles.first)),
        duration: const Duration(seconds: 5),
      );
    });
  }

  /// Re-adds one session document. Returns false when its file could not be
  /// read (moved or deleted) so the caller can warn; a path-only tab reads
  /// nothing here, so its failure surfaces later, when it is first shown (see
  /// [_materializeDeferredPath]).
  Future<bool> _reopenSessionDocument(SessionDocument doc,
      {bool eager = true}) async {
    final readPath = doc.readPath;
    if (readPath == null) return true;
    // Desktop restores by its writable origin; a mobile pick has none and
    // restores from its private snapshot instead.
    final originPath = doc.path.isNotEmpty ? doc.path : null;

    // Desktop origin: restore every tab immediately, without awaiting even a
    // metadata probe. A cloud provider can stall file coordination for one
    // origin; making the restore loop await it would hide every later tab until
    // that provider responded. Only the selected tab starts reading now; the
    // rest stay path-only until the background restore reaches them or the
    // user selects one.
    if (progressiveOpenSupported(originPath)) {
      final tab = DocumentTab.deferredPath(
        title: doc.title,
        originPath: originPath!,
        originBookmark: doc.bookmark,
        cachePath: doc.cachePath,
      );
      _addTab(tab, restored: true);
      if (eager) _materializeDeferredPath(tab);
      return true;
    }

    // Snapshot-only restore (mobile private cache, or a platform without
    // progressive open): read the bytes and defer only the parse.
    final loading = _openLoading(
      doc.title,
      originPath: originPath,
      originBookmark: doc.bookmark,
      cachePath: doc.cachePath,
      restored: true,
    );
    // Il file in cui "Salva" riscrive resta quello di prima del riavvio.
    loading.originUri = doc.uri;
    Future<bool> read() async {
      try {
        final bytes = await readPdfAtPath(readPath, bookmark: doc.bookmark);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return true;
        // Reading the bytes already confirmed the file is still there (a gone
        // file threw and dropped its placeholder above); defer the parse so a
        // multi-document session doesn't open every file at once on launch. The
        // active tab materializes as soon as it's shown (see _buildBody).
        // Il ripristino non tocca i recenti: l'ordine resta quello delle
        // aperture fatte dall'utente.
        _replaceLoadingTab(
          loading,
          DocumentTab.deferred(
            title: doc.title,
            bytes: bytes,
            originPath: originPath,
            originBookmark: doc.bookmark,
            cachePath: doc.cachePath,
          ),
        );
        return true;
      } catch (e) {
        // The file is gone (moved/deleted): drop the placeholder and let the
        // caller warn once for the whole restore.
        AppDevTools.instance.addLog('deferred open failed (file moved?): $e',
            level: DevLogLevel.error);
        if (mounted) await _closeTabs([loading]);
        return false;
      }
    }

    if (!eager) {
      // Si legge dopo, in secondo piano: la scheda c'e' gia' al suo posto.
      _backgroundRestore.add(MapEntry(doc.title, read));
      return true;
    }
    return read();
  }

  /// Le schede che l'app ha creato lei (foto su un foglio, nuovo documento,
  /// scansione) non hanno un file: per riaprirle all'avvio se ne tiene una
  /// copia interna, riscritta ogni volta che l'app va in secondo piano.
  final Set<DocumentTab> _ownSnapshot = {};
  final Set<DocumentTab> _snapshotting = {};

  Future<void> _snapshotKeylessTabs({bool refresh = false}) async {
    for (final tab in List.of(_tabs)) {
      final session = tab.session;
      if (session == null || _snapshotting.contains(tab)) continue;
      if (tab.originPath != null && tab.originPath!.isNotEmpty) continue;
      final mine = _ownSnapshot.contains(tab);
      if (tab.cachePath != null && !mine) continue;
      if (mine && !refresh) continue;
      _snapshotting.add(tab);
      try {
        final key = await cacheOpenedPdf(session.bytes);
        if (key != null && mounted && _tabs.contains(tab)) {
          tab.cachePath = key;
          _ownSnapshot.add(tab);
          _autosave.noteMetadataChanged(tab);
        }
      } catch (e) {
        AppDevTools.instance
            .addLog('tab snapshot failed: $e', level: DevLogLevel.error);
      } finally {
        _snapshotting.remove(tab);
      }
    }
  }

  Future<void> _refreshSnapshots() async {
    if (!widget.ownsApplicationSession) return;
    await _snapshotKeylessTabs(refresh: true);
    await _persistSession();
  }

  /// Persists the current open set (file-backed tabs, in order) so the next
  /// launch can restore it. A no-op until the previous session has been read
  /// back, so early opens can't clobber the stored set before [_restoreSession].
  Future<void> _persistSession() async {
    // Every tab-set mutation lands here, so this is also where the crash-
    // recovery mirror learns which documents it should be watching. It runs
    // ahead of the session-load gate below: a document opened before the last
    // session has been read back still deserves its unsaved edits protected.
    _autosave.syncTracking(_tabs);
    _history.syncTracking(_tabs);
    _rememberActive();
    final slot = _sessionSlot;
    if (!(slot != null || widget.ownsApplicationSession) || !_sessionLoaded) {
      return;
    }
    await _snapshotKeylessTabs();
    final documents = <SessionDocument>[];
    final seen = <String, int>{};
    var activeInSession = 0;
    final activeTab = _active;
    for (final tab in _tabs) {
      final path = tab.originPath;
      final cachePath = tab.cachePath;
      // Track by the writable origin (desktop) or the private snapshot
      // (mobile file cache / web IndexedDB); tabs with neither (a derived or
      // comparison tab, or a web pick whose snapshot failed) can't be read back
      // and are skipped.
      final key = (path != null && path.isNotEmpty) ? path : cachePath;
      if (key == null || key.isEmpty) continue;
      // Un doppione non va nell'elenco, ma se e' quello sullo schermo vale la
      // posizione del suo gemello.
      final twin = seen[key];
      if (identical(tab, activeTab)) {
        activeInSession = twin ?? documents.length;
      }
      if (twin != null) continue;
      seen[key] = documents.length;
      documents.add(SessionDocument(
          title: tab.title,
          path: path ?? '',
          cachePath: cachePath,
          bookmark: tab.originBookmark,
          uri: tab.originUri));
    }
    if (slot == null) {
      await _session.save(documents, activeIndex: activeInSession);
      return;
    }
    // Multi-window: each window writes its own documents into the shared
    // session; the primary window also remembers which tab was on screen.
    await slot.save(documents);
    if (widget.ownsApplicationSession) {
      await _session.saveActiveIndex(activeInSession);
    }
  }

  /// Serializes snapshot writes plus their Recent updates against pruning.
  Future<void> _recentCacheWork = Future<void>.value();

  /// Mette [work] in coda dopo i lavori sulle copie dei recenti. Un lavoro
  /// che fallisce non deve bloccare quelli dopo: se la catena restava in
  /// errore, da quel momento nessun documento aperto veniva piu' scritto nei
  /// recenti (restavano solo quelli vecchi).
  Future<void> _queueRecentCacheWork(Future<void> Function() work) {
    final run = _recentCacheWork.then((_) => work());
    _recentCacheWork = run.catchError((Object error, StackTrace stack) {
      AppLog.instance.error('Recenti', 'Lavoro sulle copie non riuscito: $error');
      AppDevTools.instance
          .addLog('recent cache work failed: $error', level: DevLogLevel.error);
    });
    return run;
  }

  /// Prunes unreferenced snapshots/thumbnails and enforces the web byte budget.
  void _pruneRecentCache() {
    unawaited(_queueRecentCacheWork(_pruneRecentCacheNow).catchError((_) {}));
  }

  Future<void> _pruneRecentCacheNow() async {
    if (!mounted) return;
    final keep = {
      for (final entry in _recents.items)
        if (entry.cachePath != null) entry.cachePath!,
      for (final tab in _tabs)
        if (tab.cachePath != null) tab.cachePath!,
    };
    final available = await pruneCachedPdfs(keep);
    if (!mounted) return;
    if (available != null) {
      await _recents.updateCachedAvailability(keep, available);
    }
    unawaited(_recentThumbnails.retain([
      ..._recents.items,
      for (final tab in _tabs)
        if (_tabThumbnailEntry(tab) case final entry?) entry,
    ]));
  }

  // --- opening -------------------------------------------------------------

  /// Opens [bytes] in a brand-new tab and makes it active, recording a recent.
  /// Con [background] la scheda va in fondo senza prendere il posto di quella
  /// aperta (vedi [_addTab]). Restituisce la scheda creata.
  DocumentTab _openBytes(Uint8List bytes, String title,
      {String? originPath, String? originBookmark, bool background = false}) {
    Uint8List? photo;
    if (!looksLikePdf(bytes)) {
      photo = bytes;
      bytes = imageBytesToPdf(bytes, sizeId: kAutoPhotoSize);
      title = imageTitleAsPdf(title);
    }
    final photoTab = DocumentTab.document(
      title: title,
      bytes: bytes,
      preferences: _prefs,
      originPath: originPath,
      originBookmark: originBookmark,
    );
    photoTab.sourcePhoto = photo;
    // La foto si ricorda: dopo un riavvio "Misura della foto" resta.
    if (photo != null) unawaited(rememberPhotoSource(bytes, photo));
    _addTab(photoTab, background: background);
    _recents.add(title: title, path: originPath, bookmark: originBookmark);
    return photoTab;
  }

  void _openError(String title, String error) {
    AppDevTools.instance
        .addLog('open error: $title - $error', level: DevLogLevel.error);
    _addTab(DocumentTab.error(title: title, error: error));
  }

  String _openFailureDetail(String title, Object error) {
    AppDevTools.instance.addLog(
      'open failure: $title - $error',
      level: DevLogLevel.error,
    );
    return appL10n(context).editorCouldNotOpenDetail(
      pdfDisplayName(title),
      openErrorSummary(error),
    );
  }

  void _openHandoff(DocumentHandoff handoff) {
    insertTab(handoff, _tabs.length);
  }

  DocumentTab _tabFromHandoff(DocumentHandoff handoff) => DocumentTab.document(
        title: handoff.title,
        bytes: handoff.bytes,
        preferences: _prefs,
        originPath: handoff.originPath,
        originBookmark: handoff.originBookmark,
        originToken: handoff.originToken,
        cachePath: handoff.cachePath,
        savedLength: handoff.savedLength,
      );

  @override
  bool insertTab(DocumentHandoff handoff, int insertionIndex) {
    if (!mounted) return false;
    try {
      final tab = _tabFromHandoff(handoff);
      final index = insertionIndex.clamp(0, _tabs.length).toInt();
      setState(() {
        _tabStripController.clearWidthHold();
        _tabSet.insert(index, tab);
      });
      _recents.add(
        title: handoff.title,
        path: handoff.originPath,
        cachePath: handoff.cachePath,
        bookmark: handoff.originBookmark,
      );
      unawaited(_persistSession());
      return true;
    } catch (error) {
      AppDevTools.instance.addLog(
        'tab handoff failed: $error',
        level: DevLogLevel.error,
      );
      return false;
    }
  }

  @override
  int get windowHandle => _nativeWindowHandle!;

  bool get _nativeTabDragging => _registeredTabDragCoordinator != null;

  @override
  bool containsTab(DocumentTab tab) => mounted && _tabs.contains(tab);

  @override
  bool removeTab(DocumentTab tab) {
    if (!containsTab(tab)) return false;
    _removeTabs([tab]);
    return true;
  }

  @override
  void closeWindowIfEmpty() {
    if (!mounted || _tabs.isNotEmpty) return;
    // Let _removeTabs finish painting out the transferred tab and dispose its
    // session before the native view disappears. Its post-frame callback was
    // registered first, so disposal also runs before this close request.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _tabs.isNotEmpty) return;
      unawaited(_windowCloseCoordinator?.closeWindow());
    });
  }

  @override
  bool openTabInNewWindow(DocumentHandoff handoff) {
    final open = widget.onNewWindow;
    return mounted && open != null && open(context, document: handoff);
  }

  @override
  bool reorderTab(DocumentTab tab, int insertionIndex) {
    final oldIndex = _tabs.indexOf(tab);
    if (oldIndex < 0) return false;
    var newIndex = insertionIndex.clamp(0, _tabs.length).toInt();
    if (oldIndex < newIndex) newIndex--;
    newIndex = newIndex.clamp(0, _tabs.length - 1).toInt();
    if (oldIndex != newIndex) _reorderTabs(oldIndex, newIndex);
    return true;
  }

  @override
  int? tabInsertionIndex(Offset localPoint) {
    final stripContext = _tabStripContext;
    final strip = stripContext != null && stripContext.mounted
        ? stripContext.findRenderObject()
        : null;
    if (strip is! RenderBox || !strip.attached) return null;
    final stripRect = strip.localToGlobal(Offset.zero) & strip.size;
    if (!stripRect.contains(localPoint)) return null;
    if (_tabs.isEmpty) return 0;

    final tabWidth = _tabStripController.lastRenderedTabWidth;
    final tabsWidth = _tabStripController.lastRenderedTabsWidth;
    if (tabWidth <= 0 || tabsWidth <= 0) {
      return _tabs.length;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // The tab list is always the Row's first child, so it begins at the
    // strip's logical leading edge. Derive its coordinates from the stable
    // outer strip instead of a GlobalKey on the MouseRegion: rebuilding that
    // region for live hover feedback briefly left its RenderObject unavailable
    // and every same-strip drop fell back to the append slot.
    final visibleOffset =
        rtl ? stripRect.right - localPoint.dx : localPoint.dx - stripRect.left;
    if (visibleOffset < 0) return 0;
    if (visibleOffset > tabsWidth) return _tabs.length;
    final scroll = _tabStripController.scrollController;
    final scrollOffset = scroll.hasClients ? scroll.offset : 0.0;
    const listPadding = 4.0;
    var contentOffset = visibleOffset + scrollOffset - listPadding;
    final externalGap = _externalTabDragGap;
    if (externalGap != null) {
      final gapStart = externalGap * tabWidth;
      final gapEnd = gapStart + tabWidth;
      if (contentOffset >= gapStart && contentOffset <= gapEnd) {
        return externalGap;
      }
      if (contentOffset > gapEnd) contentOffset -= tabWidth;
    }
    return ((contentOffset / tabWidth) + 0.5)
        .floor()
        .clamp(0, _tabs.length)
        .toInt();
  }

  int? get _externalTabDragGap {
    final preview = _registeredTabDragCoordinator?.preview;
    if (preview?.targetWindowHandle != _nativeWindowHandle ||
        preview?.insertionIndex == null ||
        _tabs.contains(preview?.tab)) {
      return null;
    }
    return preview!.insertionIndex!.clamp(0, _tabs.length).toInt();
  }

  double _tabDragShift(int index) {
    final preview = _registeredTabDragCoordinator?.preview;
    final insertion = preview?.targetWindowHandle == _nativeWindowHandle
        ? preview?.insertionIndex
        : null;
    if (insertion == null) return 0;

    final sourceIndex = _tabs.indexOf(preview!.tab);
    if (sourceIndex < 0) return index >= insertion ? 1 : 0;
    if (index == sourceIndex) return 0;

    var destination = insertion.clamp(0, _tabs.length).toInt();
    if (sourceIndex < destination) destination--;
    destination = destination.clamp(0, _tabs.length - 1).toInt();
    if (destination < sourceIndex &&
        index >= destination &&
        index < sourceIndex) {
      return 1;
    }
    if (destination > sourceIndex &&
        index > sourceIndex &&
        index <= destination) {
      return -1;
    }
    return 0;
  }

  /// Adds [tab] to the strip and makes it active.
  ///
  /// A tab added by startup restore ([restored]) is the exception on both
  /// counts: it joins the restored block at the head of the strip instead of
  /// the end, and it takes focus only while nothing else is open. A document
  /// the user asked for - the file the OS launched us with - keeps its place
  /// at the end and stays the one on screen, whichever order the two
  /// asynchronous sources happen to resolve in.
  void _addTab(DocumentTab tab,
      {bool restored = false, String? createdKind, bool background = false}) {
    if (!tab.isLoading) _logOpened(tab, restored: restored);
    if (createdKind != null) {
      unawaited(CreatedStore.instance.add(kind: createdKind, title: tab.title));
    }
    setState(() {
      _tabStripController.clearWidthHold();
      _tabSet.add(tab, restored: restored, activate: !background);
    });
    unawaited(_persistSession());
  }

  DocumentTab _openLoading(String title,
      {String? originPath,
      String? originBookmark,
      String? originToken,
      String? cachePath,
      bool restored = false}) {
    final tab = DocumentTab.loading(
        title: title,
        originPath: originPath,
        originBookmark: originBookmark,
        originToken: originToken,
        cachePath: cachePath);
    _addTab(tab, restored: restored);
    return tab;
  }

  /// Scrive nel Log che un documento e' stato aperto.
  void _logOpened(DocumentTab tab, {bool restored = false}) {
    if (tab.error != null) {
      AppLog.instance.error(
        'Apertura documento',
        'Apertura non riuscita: "${tab.title}" - ${tab.error}',
      );
      return;
    }
    AppLog.instance.info(
      'Apertura documento',
      'Aperto "${tab.title}"${restored ? ' (sessione precedente)' : ''}',
    );
  }

  bool _replaceLoadingTab(DocumentTab loading, DocumentTab replacement) {
    final index = _tabs.indexOf(loading);
    if (index == -1) {
      replacement.dispose();
      return false;
    }
    // Swap in place, leaving the selection alone: the placeholder is normally
    // the active tab already, and when it isn't - a session restore finishing
    // behind the file the OS launched us with - stealing focus here would undo
    // the ordering _addTab just got right.
    replacement.lastModified = _tabs[index].lastModified;
    replacement.originUri ??= loading.originUri;
    setState(() => _tabSet.replace(loading, replacement));
    _logOpened(replacement);
    unawaited(_persistSession());
    return true;
  }

  /// Costruisce la scheda del documento [bytes]. Se il PDF e' protetto chiede
  /// la password, e la richiede finche' e' giusta. Se si annulla chiude la
  /// scheda [loading] e restituisce null.
  Future<DocumentTab?> _documentAskingPassword(
    DocumentTab loading, {
    required String title,
    required Uint8List bytes,
    String? originPath,
    String? originBookmark,
    String? cachePath,
  }) async {
    var password = '';
    while (true) {
      try {
        return DocumentTab.document(
          title: title,
          bytes: bytes,
          preferences: _prefs,
          originPath: originPath,
          originBookmark: originBookmark,
          cachePath: cachePath,
          password: password,
        );
      } on CosPasswordException {
        if (!mounted) return null;
        final typed = await askPdfPassword(context,
            name: pdfDisplayName(title), wrong: password.isNotEmpty);
        if (typed == null) {
          if (mounted) await _closeTabs([loading]);
          return null;
        }
        password = typed;
      }
    }
  }

  Future<void> _openLoadedBytes(
    Future<Uint8List> bytesFuture, {
    required String title,
    String? originPath,
    String? originBookmark,
    String? errorTitle,
    bool defer = false,
    DocumentTab? into,
  }) async {
    final loading = into ??
        _openLoading(
          title,
          originPath: originPath,
          originBookmark: originBookmark,
        );
    AppDevTools.instance
        .addLog('open-trace: "$title" placeholder shown, awaiting bytes '
            '(defer=$defer, path=${originPath ?? "-"})');
    try {
      var rawBytes = await bytesFuture;
      // An XDP package opens as the PDF it embeds with its form data filled
      // in. The result is a new document - saving must not write a PDF over
      // the .xdp - so it keeps no origin and takes a .pdf title.
      if (pdfFromXdpPackage(rawBytes) case final pdf?) {
        rawBytes = pdf;
        title = pdfTitleForXdp(title);
        originPath = null;
        originBookmark = null;
      }
      // Un file Word, Excel o PowerPoint diventa un PDF (con DartPDF
      // Convertitore se c'e'). Il risultato e' un documento nuovo: salvare
      // non deve scrivere un PDF sul file originale.
      final officeExt =
          looksLikePdf(rawBytes) ? null : officeExtensionOf(rawBytes, title);
      if (officeExt != null) {
        rawBytes = await _convertOffice(rawBytes, title, officeExt);
        title = imageTitleAsPdf(title);
        originPath = null;
        originBookmark = null;
      }
      final isPhoto = !looksLikePdf(rawBytes);
      final bytes =
          await imageBytesToPdfAsync(rawBytes, sizeId: kAutoPhotoSize);
      if (isPhoto) title = imageTitleAsPdf(title);
      AppDevTools.instance
          .addLog('open-trace: "$title" bytes ready — ${bytes.length} B; '
              'waiting for end of frame');
      // Let the loading tab paint before constructing the edit session, which
      // synchronously opens the PDF and can be noticeable for large files.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      AppDevTools.instance.addLog(
          'open-trace: "$title" building ${defer ? "deferred tab" : "session"}');
      // A batch open ([defer]) parses only the tab the user lands on; the
      // rest stay unparsed until first activated (see _materializeDeferred),
      // so opening many large files no longer stalls on every one at once.
      final tab = defer
          ? DocumentTab.deferred(
              title: title,
              bytes: bytes,
              originPath: originPath,
              originBookmark: originBookmark,
            )
          : await _documentAskingPassword(
              loading,
              title: title,
              bytes: bytes,
              originPath: originPath,
              originBookmark: originBookmark,
            );
      // Password annullata: la scheda e' gia' chiusa.
      if (tab == null) return;
      if (isPhoto) {
        tab.sourcePhoto = rawBytes;
        // La foto si ricorda: dopo un riavvio "Misura della foto" resta.
        unawaited(rememberPhotoSource(bytes, rawBytes));
      } else {
        // Un PDF nato da una foto (riaperto dai recenti) ritrova la sua foto.
        unawaited(_recallPhotoFor(tab, bytes));
      }
      final opened = _replaceLoadingTab(loading, tab);
      AppDevTools.instance.addLog(
          'open-trace: "$title" tab ${opened ? "shown" : "replace-skipped"}');
      if (opened) {
        // With a reusable file origin (desktop) or no writable store (web),
        // record the recent right away. Without one (mobile), snapshot the
        // bytes off the open hot path - awaiting the disk write here would hold
        // the loading placeholder up - and record the recent once it lands.
        if (originPath == null && canCacheRecentPdfs) {
          unawaited(_snapshotOpenedDocument(tab, bytes));
        } else {
          _recents.add(
              title: title, path: originPath, bookmark: originBookmark);
        }
      }
    } catch (e) {
      if (!mounted) return;
      _replaceLoadingTab(
        loading,
        DocumentTab.error(
          title: errorTitle ?? title,
          error: _openFailureDetail(errorTitle ?? title, e),
        ),
      );
    }
  }

  /// Snapshots a just-opened mobile document's [bytes] into the app's private
  /// store so it can reopen from Recent / restore next launch without a fresh
  /// pick, then records the recent (and re-persists the session) once the
  /// snapshot is on disk. Runs off the open hot path - the tab is already
  /// visible - so a slow disk write never blocks the loading placeholder.
  Future<void> _snapshotOpenedDocument(DocumentTab tab, Uint8List bytes) {
    // A prune must not delete a snapshot between its write and its Recent add.
    return _queueRecentCacheWork(() async {
      await _snapshotOpenedDocumentNow(tab, bytes);
      await _pruneRecentCacheNow();
    });
  }

  Future<void> _snapshotOpenedDocumentNow(
      DocumentTab tab, Uint8List bytes) async {
    if (!mounted) return;
    String? cachePath;
    try {
      cachePath = await cacheOpenedPdf(bytes);
    } catch (e) {
      // La copia non si e' scritta: il documento va comunque nei recenti.
      AppLog.instance.error('Recenti', 'Copia del documento non scritta: $e');
    }
    if (!mounted) return;
    // Il documento va nei recenti anche se la scheda e' stata chiusa o
    // sostituita (anteprima -> documento, scheda rimandata) mentre la copia si
    // scriveva: un file aperto non deve sparire dall'elenco per questo.
    final stillOpen = _tabs.contains(tab);
    if (cachePath == null) {
      // The snapshot failed: still record a (non-reopenable) recent.
      await _recents.add(
          title: tab.title, bookmark: tab.originBookmark, uri: tab.originUri);
      return;
    }
    if (stillOpen) tab.cachePath = cachePath;
    await _recents.add(
        title: tab.title,
        cachePath: cachePath,
        bookmark: tab.originBookmark,
        uri: tab.originUri);
    if (stillOpen) unawaited(_persistSession());
  }

  /// Builds the edit session for a [DocumentTab.deferred] tab the first time
  /// it is shown, swapping it for a real document tab in place. The heavy
  /// parse runs after the current frame paints the placeholder, so landing on
  /// a deferred tab feels the same as opening a fresh document - and the tabs
  /// the user never visits are never parsed.
  void _materializeDeferred(DocumentTab tab) {
    if (tab.materializing) return;
    tab.materializing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final index = _tabs.indexOf(tab);
      final bytes = tab.deferredBytes;
      if (index == -1 || bytes == null) return;
      AppDevTools.instance
          .addLog('open-trace: materializing deferred "${tab.title}" '
              '— building session over ${bytes.length} B');
      final built = DocumentTab.document(
        title: tab.title,
        bytes: bytes,
        preferences: _prefs,
        originPath: tab.originPath,
        originBookmark: tab.originBookmark,
        cachePath: tab.cachePath,
      )..originUri = tab.originUri;
      built.lastModified = _tabs[index].lastModified;
      setState(() => _tabSet.replace(tab, built));
      AppDevTools.instance.addLog(
          'open-trace: materialized deferred "${tab.title}" — session ready');
      unawaited(_persistSession());
    });
  }

  /// Opens a [DocumentTab.deferredPath] (a session-restored file known only by
  /// its path) the first time it is shown, progressively and in place. The read
  /// starts after the placeholder paints, so landing on a restored tab feels
  /// like a fresh progressive open - and restored tabs the user never visits
  /// never read a byte.
  void _materializeDeferredPath(DocumentTab tab) {
    if (tab.materializing) return;
    tab.materializing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !_tabs.contains(tab) || tab.originPath == null) return;
      await _openProgressive(
        title: tab.title,
        path: tab.originPath!,
        bookmark: tab.originBookmark,
        cachePath: tab.cachePath,
        into: tab,
        // Session restoration is best-effort. A source that disappeared since
        // the previous run (moved, renamed, deleted) gets a warning toast
        // rather than a permanent error tab: the fallback closes this clean
        // placeholder when the callback reports that it handled the failure.
        onOpenFailed: (_) {
          _warnFilesUnavailable([tab.title]);
          return true;
        },
      );
    });
  }

  /// Builds the ranged byte source for a progressive open from whichever origin
  /// the tab has: a desktop file [path] (optionally security-scoped by
  /// [bookmark]) or a mobile reference [token] (#364).
  PdfByteSource _progressiveSource({
    String? path,
    String? bookmark,
    String? token,
    PdfCancelToken? cancel,
    void Function(int received, int? total)? onProgress,
  }) {
    if (token != null && token.isNotEmpty) {
      return pdfByteSourceForMobileToken(token,
          cancelToken: cancel, onProgress: onProgress);
    }
    return pdfByteSourceForPath(path!,
        bookmark: bookmark, cancelToken: cancel, onProgress: onProgress);
  }

  /// Reads an origin whole (the fallback behind a progressive open): a desktop
  /// [path] through the normal path read, or a mobile [token] by draining its
  /// ranged source. Both yield the complete bytes the edit session needs.
  Future<Uint8List> _readOriginFully({
    String? path,
    String? bookmark,
    String? token,
  }) async {
    if (token != null && token.isNotEmpty) {
      final source = pdfByteSourceForMobileToken(token);
      try {
        return await readSourceFully(source);
      } finally {
        await source.close();
      }
    }
    return readPdfAtPath(path!, bookmark: bookmark);
  }

  /// Opens a file-backed document progressively: the ranged loader assembles
  /// just the header/xref/live-object bytes needed to render, so the viewer
  /// paints read-only in ~1-2 s even from a slow cloud-synced file, then the
  /// complete bytes stream in behind that first paint and the tab swaps to a
  /// full edit session. Save / Digitally sign light up only after the swap
  /// (a preview tab has no session, so those actions stay disabled meanwhile).
  ///
  /// Returns once the first paint (or a fallback full read) is on screen; the
  /// background read finishes later. Falls back to the plain full read the rest
  /// of the app uses if the progressive first paint can't be assembled, so
  /// nothing a normal open handles regresses. Opened from a desktop file [path]
  /// (see [progressiveOpenSupported]) or a mobile reference [token] (#364, see
  /// [supportsMobileProgressiveOpen]); [onOpenFailed] lets recents drop a stale
  /// entry.
  ///
  /// Pass [into] to reuse an existing placeholder tab (a lazily-materialized
  /// [DocumentTab.deferredPath] from session restore) instead of adding a fresh
  /// loading tab.
  Future<void> _openProgressive({
    required String title,
    String? path,
    String? bookmark,
    String? token,
    String? cachePath,
    int? declaredBytes,
    String? provider,
    bool Function(Object error)? onOpenFailed,
    DocumentTab? into,
  }) async {
    assert((path != null) != (token != null),
        'a progressive open needs exactly one of path/token');
    final loading = into ??
        _openLoading(
          title,
          originPath: path,
          originBookmark: bookmark,
          originToken: token,
          cachePath: cachePath,
        );
    final cancel = PdfCancelToken();
    final progress = ValueNotifier<double>(0);
    final openClock = Stopwatch()..start();
    var fetchedBytes = 0;
    var totalBytes = declaredBytes;
    // Every source reports once per read, so this counts the ranged reads.
    var reads = 0;
    final source = _progressiveSource(
      path: path,
      bookmark: bookmark,
      token: token,
      cancel: cancel,
      onProgress: (received, total) {
        reads++;
        fetchedBytes = received;
        if (total != null && total >= 0) totalBytes = total;
      },
    );

    PdfDocument doc;
    final openStartUs = openClock.elapsedMicroseconds;
    try {
      // Fetch just the first page's worth of bytes for the read-only first
      // paint - for an image-heavy scan/CAD file the live objects are the page
      // images, so fetching every object would be the whole file (tens of
      // seconds). The background read behind the preview then completes the
      // buffer for the full edit session.
      doc = await PdfDocument.openSource(source,
          options: const PdfSourceLoadOptions(firstPaintPages: 1));
    } on PdfHttpCancelledException {
      progress.dispose();
      await source.close();
      return;
    } catch (error) {
      // The progressive first paint could not be assembled (IO error, or a
      // shape the ranged loader gives up on). Fall back to the plain read the
      // rest of the app uses, reusing the same loading placeholder.
      AppDevTools.instance.addLog(
        'open-trace: progressive-fallback '
        'platform=${defaultTargetPlatform.name} '
        'origin=${token == null ? "desktop" : "mobile"} '
        'provider="${_openTraceLabel(provider)}" '
        'name="${_openTraceLabel(title)}" '
        'fetchedBytes=$fetchedBytes '
        'totalBytes=${totalBytes ?? "unknown"} '
        'elapsedMs=${openClock.elapsedMilliseconds} '
        'errorType=${error.runtimeType}',
      );
      progress.dispose();
      await source.close();
      if (!mounted) return;
      await _openWholeFile(loading,
          title: title,
          path: path,
          bookmark: bookmark,
          token: token,
          cachePath: cachePath,
          onOpenFailed: onOpenFailed);
      return;
    }
    final openSourceUs = openClock.elapsedMicroseconds - openStartUs;
    final openReads = reads;
    final openFetchedBytes = fetchedBytes;
    final meanReadUs = openReads == 0 ? 0 : openSourceUs ~/ openReads;

    // On a local disk the whole file reads in about the time the first-paint
    // open just took, so a preview would be torn down almost as soon as it
    // mounted: a second parse, a second worker pool and a second page-0 render
    // for nothing, then blank paper while the edit session's viewer starts
    // over. When the open's reads came back local-fast, read the rest now - on
    // the same source and only after the ranged reads, so it never competes
    // with them - and build the edit session directly if the bytes land within
    // a short budget. Fast small reads only show low latency, though: a
    // network share, a USB stick or a spinning disk passes that check and then
    // can't move a big file in the budget. The read checks its own pace, so
    // those fall back to the preview a few milliseconds in instead of waiting
    // out the budget. A mobile reference pick (#364) keeps the preview: its
    // provider can't be told apart from a local file off-device.
    Future<Uint8List>? fullRead;
    final maxMeanReadMs =
        debugDirectOpenMaxMeanReadMs ?? _directOpenMaxMeanReadMs;
    final length = totalBytes;
    if (token == null &&
        length != null &&
        length > 0 &&
        openReads > 0 &&
        openSourceUs <= openReads * maxMeanReadMs * 1000) {
      final waitMs = debugDirectOpenWaitMs ??
          (2 * openSourceUs ~/ 1000)
              .clamp(_directOpenMinWaitMs, _directOpenMaxWaitMs);
      final readStartUs = openClock.elapsedMicroseconds;
      final read = PacedWholeRead.start(
        source,
        length: length,
        budget: Duration(milliseconds: waitMs),
        onProgress: (received, total) {
          // The tab may have been closed (and this notifier disposed) while
          // the read was in flight.
          if (cancel.isCancelled) return;
          progress.value = (received / total).clamp(0.0, 1.0);
        },
      );
      fullRead = read.bytes;
      Uint8List? full;
      Object? readError;
      try {
        full = await Future.any<Uint8List?>(
            [read.bytes, read.behind.then((_) => null)]);
      } catch (error) {
        // Failed: mount the preview as before and let _finishProgressive take
        // over this same read (and its error), so the file is never read
        // twice.
        readError = error;
      }
      final trace = 'platform=${defaultTargetPlatform.name} '
          'name="${_openTraceLabel(title)}" '
          'reads=$openReads '
          'meanReadUs=$meanReadUs '
          'openSourceMs=${openSourceUs ~/ 1000} '
          'waitMs=$waitMs '
          'totalBytes=$length '
          'firstChunkUs=${read.firstChunkTime?.inMicroseconds ?? "pending"}';
      if (full != null) {
        AppDevTools.instance.addLog('open-trace: fast-path direct $trace '
            'fullReadMs=${(openClock.elapsedMicroseconds - readStartUs) ~/ 1000} '
            'elapsedMs=${openClock.elapsedMilliseconds}');
      } else if (readError == null && !read.behindAtDeadline) {
        // Fell behind early: the preview goes up now, and the read carries on
        // behind it.
        AppDevTools.instance.addLog('open-trace: fast-path skipped $trace '
            'behindAtBytes=${read.behindAtBytes} '
            'waitedMs=${read.behindAfter?.inMilliseconds}');
      } else {
        AppDevTools.instance.addLog('open-trace: fast-path missed $trace '
            'reason=${readError == null ? 'deadline' : 'error'} '
            'waitedMs=${(openClock.elapsedMicroseconds - readStartUs) ~/ 1000}');
      }
      if (!mounted || !_tabs.contains(loading)) {
        // Closed during the wait. Stop the read rather than parse a whole
        // document (or mount a preview) that would be thrown away at once.
        cancel.cancel();
        progress.dispose();
        await source.close();
        return;
      }
      if (full != null) {
        // The sparse first-paint document is dropped unused.
        progress.dispose();
        await source.close();
        // The read has succeeded, so anything that fails from here is the
        // parse. Like the preview's swap, that leaves an error tab in place:
        // onOpenFailed is for an origin that can't be read (Recents drops the
        // entry, a restore closes quietly), and this one could.
        await _openWholeFile(loading,
            title: title,
            path: path,
            bookmark: bookmark,
            cachePath: cachePath,
            bytes: full);
        return;
      }
    }

    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) {
      progress.dispose();
      cancel.cancel();
      await source.close();
      return;
    }

    final preview = DocumentTab.preview(
      title: title,
      document: doc,
      previewBytes: doc.cos.bytes,
      progress: progress,
      cancel: cancel,
      originPath: path,
      originBookmark: bookmark,
      originToken: token,
      cachePath: cachePath,
    );
    if (!_replaceLoadingTab(loading, preview)) {
      // The loading tab was closed while opening; preview.dispose() cancels the
      // load and frees the progress notifier.
      await source.close();
      return;
    }
    // Record the recent on first paint, so a briefly-opened document still
    // lands in the list even if it's closed before the full read completes.
    // A mobile pick has no reopenable origin yet (path/cachePath both null - it
    // snapshots on the full-read swap); skip it here so it doesn't briefly show
    // a non-reopenable recent, and let the swap add it once the snapshot lands.
    if (path != null || cachePath != null) {
      _recents.add(
          title: title, path: path, cachePath: cachePath, bookmark: bookmark);
    }
    AppDevTools.instance.addLog(
        'progressive open: "$title" first paint — ${doc.pageCount} pages; '
        'reading full file…');
    AppDevTools.instance.addLog(
      'open-trace: first-paint '
      'platform=${defaultTargetPlatform.name} '
      'origin=${token == null ? "desktop" : "mobile"} '
      'provider="${_openTraceLabel(provider)}" '
      'name="${_openTraceLabel(title)}" '
      'mode=progressive seekable=true '
      'fetchedBytes=$openFetchedBytes '
      'totalBytes=${totalBytes ?? "unknown"} '
      'fetchedPercent=${_openTracePercent(openFetchedBytes, totalBytes)} '
      'elapsedMs=${openClock.elapsedMilliseconds} '
      'pages=${doc.pageCount} '
      'reads=$openReads meanReadUs=$meanReadUs',
    );

    // Stream the rest in behind the first paint (or keep streaming the read a
    // local-looking open already started), then swap to a full session.
    unawaited(_finishProgressive(preview, source, fullRead: fullRead));
  }

  /// The background half of [_openProgressive]: reads the whole file (reporting
  /// progress on the preview's [DocumentTab.progress]) and swaps the read-only
  /// [preview] for a full edit session once the complete bytes land. A
  /// [fullRead] already in flight on [source] is awaited instead of starting
  /// another.
  Future<void> _finishProgressive(DocumentTab preview, PdfByteSource source,
      {Future<Uint8List>? fullRead}) async {
    final progress = preview.progress!;
    final cancel = preview.cancel!;
    try {
      final full = await (fullRead ??
          readSourceFully(
            source,
            cancelToken: cancel,
            onProgress: (received, total) {
              if (total != null && total > 0) {
                progress.value = (received / total).clamp(0.0, 1.0);
              }
            },
          ));
      await source.close();
      if (!mounted) return;
      if (_swapPreviewToDocument(preview, full)) {
        AppDevTools.instance
            .addLog('progressive open: "${preview.title}" full read complete — '
                '${full.length} bytes');
      }
    } on PdfHttpCancelledException {
      // The tab was closed mid-read (its dispose fired the token); the preview
      // is already gone, so there is nothing to swap.
      await source.close();
    } catch (error) {
      await source.close();
      if (!mounted || !_tabs.contains(preview)) return;
      // First paint worked but the full read failed. Try the plain read so the
      // user still gets a fully-editable document where possible; otherwise
      // surface the error in place of the preview.
      try {
        final full = await _readOriginFully(
          path: preview.originPath,
          bookmark: preview.originBookmark,
          token: preview.originToken,
        );
        if (!mounted) return;
        _swapPreviewToDocument(preview, full);
      } catch (error2) {
        if (!mounted) return;
        final index = _tabs.indexOf(preview);
        if (index == -1) return;
        final replacement = DocumentTab.error(
          title: preview.title,
          error: _openFailureDetail(preview.title, error2),
        );
        setState(() => _tabSet.replace(preview, replacement));
      }
    }
  }

  /// Replaces the read-only [preview] with a full [DocumentTab.document] built
  /// from the complete [bytes], in place (keeping the tab's position and, if it
  /// is active, focus). Returns false if the tab was closed meanwhile.
  bool _swapPreviewToDocument(DocumentTab preview, Uint8List bytes) {
    final index = _tabs.indexOf(preview);
    if (index == -1) return false;
    final built = DocumentTab.document(
      title: preview.title,
      bytes: bytes,
      preferences: _prefs,
      originPath: preview.originPath,
      originBookmark: preview.originBookmark,
      cachePath: preview.cachePath,
    )..originUri = preview.originUri;
    built.lastModified = _tabs[index].lastModified;
    setState(() => _tabSet.replace(preview, built));
    // A mobile progressive open (#364) has no reopenable origin - the reference
    // token dies with the pick - so snapshot the now-complete bytes into the
    // app's private store, behind the first paint, so Recent/restore reopen
    // from the local copy instead of re-picking. Desktop keeps its path/bookmark
    // origin and needs no snapshot.
    if (preview.originToken != null &&
        preview.originPath == null &&
        preview.cachePath == null &&
        canCacheRecentPdfs) {
      unawaited(_snapshotOpenedDocument(built, bytes));
    }
    unawaited(_persistSession());
    return true;
  }

  /// Opens the origin whole (the app's normal open path) into the [loading]
  /// tab: the fallback when a progressive first paint can't be assembled, and
  /// the direct path when a local file's whole read landed before any preview
  /// was needed (pass those [bytes]). Otherwise reads from a desktop [path] or
  /// a mobile reference [token] (#364).
  Future<void> _openWholeFile(
    DocumentTab loading, {
    required String title,
    String? path,
    String? bookmark,
    String? token,
    String? cachePath,
    bool Function(Object error)? onOpenFailed,
    Uint8List? bytes,
  }) async {
    try {
      final whole = bytes ??
          await _readOriginFully(path: path, bookmark: bookmark, token: token);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final built = await _documentAskingPassword(loading,
          title: title,
          bytes: whole,
          originPath: path,
          originBookmark: bookmark,
          cachePath: cachePath);
      if (built == null) return;
      final opened = _replaceLoadingTab(loading, built);
      if (opened) {
        // With a reusable file origin (desktop) record the recent directly;
        // a mobile pick (no path) snapshots the bytes so Recent/restore reopen
        // from the local copy - the same reopen path a plain mobile open takes.
        if (path != null || !canCacheRecentPdfs) {
          _recents.add(
              title: title,
              path: path,
              cachePath: cachePath,
              bookmark: bookmark);
        } else {
          unawaited(_snapshotOpenedDocument(built, whole));
        }
      }
    } catch (error) {
      if (!mounted) return;
      final handled = onOpenFailed?.call(error) ?? false;
      if (handled) {
        await _closeTabs([loading]);
        return;
      }
      _replaceLoadingTab(
        loading,
        DocumentTab.error(
          title: title,
          error: _openFailureDetail(title, error),
        ),
      );
    }
  }

  Future<void> _pickAndOpen() async {
    // Resolve error-toast strings before the async gaps below.
    final l10n = appL10n(context);
    // On phones/tablets the OS picker copies the whole file into the sandbox
    // before the app sees a byte, paying the full cloud transport up front
    // (#364). Prefer the reference picker there: it keeps the original file so
    // a cloud pick can first-paint from ranged reads. Falls back to the plain
    // copy-based picker on a runner without the channel, or a non-seekable
    // provider.
    if (supportsMobileProgressiveOpen) {
      try {
        await _pickAndOpenMobile();
        return;
      } on MissingPluginException {
        // Older runner without the mobile_file channel - fall through to the
        // copy-based picker below.
      } catch (e) {
        _openError(l10n.editorOpenFailedTitle,
            l10n.editorCouldNotOpenSelected(openErrorSummary(e)));
        return;
      }
    }
    try {
      final files = await pickOpenableFiles(l10n.fileTypePdf, l10n.fileTypeXdp);
      if (files.isEmpty || !mounted) return;
      // Opening a batch: defer parsing every file but the one that ends up
      // active, so the picker doesn't freeze while it opens all of them.
      final defer = files.length > 1;
      final placeholders = _openLoadingBatch([
        for (final file in files)
          (title: file.name, originPath: originPathForPickedFile(file)),
      ]);
      for (var i = 0; i < files.length; i++) {
        final file = files[i];
        final loading = placeholders[i];
        if (!mounted) return;
        // Closed while it waited its turn - don't read it at all.
        if (!_tabs.contains(loading)) continue;
        try {
          await _openPickedFile(file, loading, defer: defer);
        } catch (e) {
          _failLoading(loading, file.name, e);
        }
      }
    } catch (e) {
      _openError(l10n.editorOpenFailedTitle,
          l10n.editorCouldNotOpenSelected(openErrorSummary(e)));
    }
  }

  Future<void> _openPickedFile(XFile file, DocumentTab loading,
      {required bool defer}) async {
    final path = originPathForPickedFile(file);
    final bookmark = await securityBookmarkForPath(path);
    // A single desktop pick opens progressively (first paint from ranged
    // reads, full bytes behind it). A batch keeps the deferred whole-file
    // path so the picker doesn't fan out many concurrent streams. An XDP
    // package is never a PDF to range-read: it converts whole, and a photo
    // is converted to a one-page PDF.
    if (!defer &&
        !isImageFileName(file.name) &&
        !isOfficeFileName(file.name) &&
        progressiveOpenSupported(path) &&
        !file.name.toLowerCase().endsWith('.xdp')) {
      await _openProgressive(
          title: file.name, path: path!, bookmark: bookmark, into: loading);
    } else {
      // Probe the pick's declared size before the read, so a stalled
      // readAsBytes shows up as "size known, bytes never ready".
      int? pickLength;
      try {
        pickLength = await file.length();
      } catch (_) {}
      AppDevTools.instance.addLog('open-trace: picked "${file.name}" '
          '(declared ${pickLength ?? "?"} B, path=${path ?? "-"}); '
          'starting readAsBytes');
      await _openLoadedBytes(
        file.readAsBytes(),
        title: file.name,
        originPath: path,
        originBookmark: bookmark,
        defer: defer,
        into: loading,
      );
    }
  }

  /// Swaps a batch [loading] placeholder whose open threw before reaching its
  /// own error handling for an error tab, so it never spins forever and the
  /// rest of the batch still opens.
  void _failLoading(DocumentTab loading, String title, Object error) {
    if (!mounted) return;
    _replaceLoadingTab(
      loading,
      DocumentTab.error(title: title, error: _openFailureDetail(title, error)),
    );
  }

  /// Puts a loading placeholder tab up for every document of a batch open at
  /// once, before any of them is touched, and returns them in order - the last
  /// ends up active, as it would have opening them one by one.
  ///
  /// The batch is then read one file at a time into these placeholders. On a
  /// network location every step of that (the stat, the macOS bookmark, the
  /// read itself) can take seconds per file; adding each placeholder only
  /// when its turn came left the welcome screen up with no sign anything was
  /// happening until the first file had been dealt with, and the rest of the
  /// batch surfacing one at a time after that.
  List<DocumentTab> _openLoadingBatch(
          List<({String title, String? originPath})> documents) =>
      [
        for (final document in documents)
          _openLoading(document.title, originPath: document.originPath),
      ];

  /// Opens phone/tablet picks through the reference picker (#364): the runner
  /// hands back a token to the *original* file (not a sandbox copy), and the
  /// loading tabs go up before anything reads it - the seekability probe comes
  /// after, since a cloud provider may download the whole file to answer it.
  /// A single seekable pick opens progressively (first paint
  /// from native ranged reads, full bytes streamed in behind it, then a private
  /// snapshot for reopen). A non-seekable provider - many cloud providers hand
  /// SAF a pipe - streams the reference whole instead, the same cost as the old
  /// picker copy. A batch defers parsing every tab but the active one, as the
  /// desktop path does. Throws [MissingPluginException] up to [_pickAndOpen] on
  /// a runner without the channel.
  Future<void> _pickAndOpenMobile() async {
    final picks = await pickPdfMobileReferences();
    if (picks.isEmpty || !mounted) return;
    final defer = picks.length > 1;
    final placeholders = _openLoadingBatch([
      for (final pick in picks) (title: pick.name, originPath: null),
    ]);
    for (var i = 0; i < picks.length; i++) {
      final pick = picks[i];
      final loading = placeholders[i];
      if (!mounted) return;
      if (!_tabs.contains(loading)) continue;
      // Con il permesso di scrittura, "Salva" riscrive questo stesso file.
      if (pick.writable) loading.originUri = pick.token;
      // The probe can take as long as the whole download, so it runs here,
      // behind the placeholder, not in the picker reply. A batch never opens
      // progressively, so it doesn't need to know.
      final seekable = pick.seekable ??
          (defer ? null : await probeMobileSeekable(pick.token));
      if (!mounted) return;
      if (!_tabs.contains(loading)) continue;
      final progressive = !defer &&
          seekable == true &&
          !isImageFileName(pick.name) &&
          !isOfficeFileName(pick.name);
      final reason = progressive
          ? 'single-seekable'
          : defer
              ? 'batch'
              : 'non-seekable';
      AppDevTools.instance.addLog(
        'open-trace: mobile-pick '
        'platform=${defaultTargetPlatform.name} '
        'provider="${_openTraceLabel(pick.provider)}" '
        'name="${_openTraceLabel(pick.name)}" '
        'declaredBytes=${pick.length ?? "unknown"} '
        'seekable=${seekable ?? "unprobed"} '
        'mode=${progressive ? "progressive" : "whole"} '
        'reason=$reason',
      );
      if (progressive) {
        await _openProgressive(
          title: pick.name,
          token: pick.token,
          declaredBytes: pick.length,
          provider: pick.provider,
          into: loading,
        );
      } else {
        // Non-seekable, or a batch we won't fan out into concurrent streams:
        // drain the reference whole (still one read of the original, no OS
        // copy) and open it like any other loaded document.
        await _openLoadedBytes(
          _readMobileOriginFullyWithTrace(pick, reason: reason),
          title: pick.name,
          defer: defer,
          into: loading,
        );
      }
    }
  }

  Future<Uint8List> _readMobileOriginFullyWithTrace(
    MobilePickedPdf pick, {
    required String reason,
  }) async {
    final clock = Stopwatch()..start();
    try {
      final bytes = await _readOriginFully(token: pick.token);
      AppDevTools.instance.addLog(
        'open-trace: whole-read '
        'platform=${defaultTargetPlatform.name} origin=mobile '
        'provider="${_openTraceLabel(pick.provider)}" '
        'name="${_openTraceLabel(pick.name)}" '
        'mode=whole reason=$reason '
        'bytes=${bytes.length} elapsedMs=${clock.elapsedMilliseconds}',
      );
      return bytes;
    } catch (_) {
      AppDevTools.instance.addLog(
        'open-trace: whole-read-failed '
        'platform=${defaultTargetPlatform.name} origin=mobile '
        'provider="${_openTraceLabel(pick.provider)}" '
        'name="${_openTraceLabel(pick.name)}" '
        'mode=whole reason=$reason elapsedMs=${clock.elapsedMilliseconds}',
      );
      rethrow;
    }
  }

  String _nextUntitledTitle() {
    final titles = {for (final tab in _tabs) tab.title};
    var number = 1;
    while (true) {
      final title = number == 1 ? 'Untitled.pdf' : 'Untitled $number.pdf';
      if (!titles.contains(title)) return title;
      number++;
    }
  }

  /// A scan is named for the day it was captured ("Scan 2026-10-11.pdf"), so
  /// it saves - and lists in Recent files - under something findable instead
  /// of "Untitled". A second scan the same day gets " (2)", and so on.
  String _nextScanTitle() =>
      scanDocumentTitle(DateTime.now(), {for (final tab in _tabs) tab.title});

  Future<void> _newDocument() async {
    final pageSize = await showNewDocumentDialog(context);
    if (!mounted || pageSize == null) return;
    final tab = DocumentTab.document(
      title: _nextUntitledTitle(),
      bytes: PdfBlankDocument.create(pageSize: pageSize),
      preferences: _prefs,
      initiallyDirty: true,
    );
    // A newly-created file is always an editing session, even if the previous
    // document had switched the whole app into read-only mode.
    _readOnly = false;
    _addTab(tab, createdKind: 'Nuovo documento');
  }

  /// Sceglie le foto: su telefono prima chiede se prenderle dalla galleria
  /// o dai file; altrove apre direttamente il selettore di file.
  Future<List<XFile>> _pickPhotoFiles() async {
    final onPhone = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (onPhone) {
      final fromGallery = await showModalBottomSheet<bool>(
        context: context,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Dalla galleria'),
                onTap: () => Navigator.pop(context, true),
              ),
              ListTile(
                leading: const Icon(Icons.folder_open),
                title: const Text('Dai file'),
                onTap: () => Navigator.pop(context, false),
              ),
            ],
          ),
        ),
      );
      if (fromGallery == null) return const [];
      if (fromGallery) return ImagePicker().pickMultiImage();
    }
    if (!mounted) return const [];
    return pickDocumentFiles(appL10n(context).fileTypePdf);
  }

  /// Importa foto (galleria o file) a grandezza reale su un foglio bianco.
  /// Con [sizeId] la misura è quella scelta; senza, si decide dalla foto e,
  /// se non si riconosce, si chiede.
  Future<void> _importPhoto({String? sizeId}) async {
    try {
      final picked = await _pickPhotoFiles();
      if (picked.isEmpty || !mounted) return;
      for (final file in picked) {
        final raw = await file.readAsBytes();
        if (!mounted) return;
        var id = sizeId;
        if (id == null && !looksLikePdf(raw)) {
          final photo = await uprightPhotoAsync(raw);
          id = detectPhotoSizeId(photo.width, photo.height);
          if (id == null) {
            if (!mounted) return;
            var choice = await _askPhotoSize();
            if (choice == 'other') {
              if (!mounted) return;
              choice = await _pickStandardSize();
            }
            if (choice == null) continue;
            id = choice.isEmpty ? null : choice;
          }
        }
        final pdf = await imageBytesToPdfAsync(raw, sizeId: id);
        if (!mounted) return;
        _openBytes(pdf, imageTitleAsPdf(file.name));
        if (id != null && id.isNotEmpty && !looksLikePdf(raw)) {
          final photo = await uprightPhotoAsync(raw);
          if (!mounted) return;
          _toast(singlePhotoReport(photo.width, photo.height, id),
              duration: const Duration(seconds: 10));
        }
      }
    } catch (e) {
      AppDevTools.instance
          .addLog('photo import failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Foto non importata: ${openErrorSummary(e)}');
    }
  }

  /// Importa con una misura scelta da tutto l'elenco.
  Future<void> _importPhotoOtherSize() async {
    final id = await _pickStandardSize();
    if (id == null || !mounted) return;
    await _importPhoto(sizeId: id);
  }

  /// Quando la forma della foto non si riconosce: chiede la misura.
  Future<String?> _askPhotoSize() => showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Che misura ha?'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'card_cie'),
              child: const Text('Carta (85,6 x 54 mm)'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'passport_id3'),
              child: const Text('Passaporto (125 x 88 mm)'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'a4'),
              child: const Text('Foglio A4 (210 x 297 mm)'),
            ),
            for (final size in List.of(kCustomSizes))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, size.id),
                child: Text(customSizeLabel(size)),
              ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, ''),
              child: const Text('Ingrandisci a tutta la larghezza del foglio'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'other'),
              child: const Text('Altra misura…'),
            ),
          ],
        ),
      );

  /// L'elenco di tutte le misure note, a tendine per argomento.
  Future<String?> _pickStandardSize() => showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Scegli la misura'),
          children: [
            if (kCustomSizes.isNotEmpty)
              ExpansionTile(
                title: const Text('Le mie misure'),
                initiallyExpanded: true,
                children: [
                  for (final size in List.of(kCustomSizes))
                    ListTile(
                      dense: true,
                      title: Text(size.name),
                      subtitle: Text(customSizeLabel(size)),
                      onTap: () => Navigator.pop(context, size.id),
                    ),
                ],
              ),
            for (final group in StandardSizeGroup.values)
              if (standardSizesIn(group).isNotEmpty)
                ExpansionTile(
                  title: Text(group.label),
                  children: [
                    for (final size in standardSizesIn(group))
                      ListTile(
                        dense: true,
                        title: Text(size.name),
                        subtitle: Text('${size.widthMm} x ${size.heightMm} mm'),
                        onTap: () => Navigator.pop(context, size.id),
                      ),
                  ],
                ),
          ],
        ),
      );

  /// Chiede a quanti dpi portare le foto sul foglio (solo verso il basso: la
  /// grandezza vera non cambia). Dà infinito per lasciarle com'erano, null se
  /// si annulla. [minDpi] e [maxDpi] sono i dpi di partenza alla misura scelta.
  Future<double?> _askPhotoDpi(double minDpi, double maxDpi) {
    final from = minDpi.round() == maxDpi.round()
        ? '${minDpi.round()} dpi'
        : 'da ${minDpi.round()} a ${maxDpi.round()} dpi';
    var choice = 'original';
    final controller = TextEditingController(text: '200');
    return showDialog<double>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) {
          Widget option(String id, String title, {String? subtitle}) =>
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(choice == id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked),
                title: Text(title),
                subtitle: subtitle == null ? null : Text(subtitle),
                onTap: () => setLocal(() => choice = id),
              );
          return AlertDialog(
            title: const Text('Risoluzione delle foto'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Alla misura scelta le foto sono a $from.'),
                  const SizedBox(height: 8),
                  option('original', 'Originale',
                      subtitle: 'Nessuna modifica ai pixel'),
                  if (maxDpi > 300)
                    option('300', 'Riduci a 300 dpi',
                        subtitle: 'Toglie pixel, la grandezza non cambia'),
                  option('other', 'Altro valore (solo in meno)'),
                  if (choice == 'other')
                    TextField(
                      controller: controller,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(suffixText: 'dpi'),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Annulla'),
              ),
              FilledButton(
                onPressed: () {
                  if (choice == '300') {
                    Navigator.pop(context, 300.0);
                  } else if (choice == 'other') {
                    final v = double.tryParse(
                        controller.text.trim().replaceAll(',', '.'));
                    if (v != null && v >= 72) Navigator.pop(context, v);
                  } else {
                    Navigator.pop(context, double.infinity);
                  }
                },
                child: const Text('Continua'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// Più foto su un solo foglio A4 bianco, ognuna alla misura vera scelta
  /// all'inizio, senza ingrandire i pixel; i dpi si possono solo abbassare, a
  /// scelta. Affiancate e mai sovrapposte. Le foto sono immagini normali del documento:
  /// si ingrandisce la pagina e si spostano col dito.
  ///
  /// Con [shared] le foto arrivano gia' lette (condivise da un'altra app, per
  /// esempio dalla galleria): non si apre il selettore e si chiede subito la
  /// misura.
  Future<void> _photosOnOneSheet({List<Uint8List>? shared}) async {
    try {
      final picked = shared == null ? await _pickPhotoFiles() : const <XFile>[];
      if (shared == null && (picked.isEmpty || !mounted)) return;
      var sizeId = await _askPhotoSize();
      if (sizeId == 'other') {
        if (!mounted) return;
        sizeId = await _pickStandardSize();
      }
      if (sizeId == null || !mounted) return;
      final real = sizeId.isEmpty ? null : sizeId;
      var photos = <UprightPhoto>[];
      var unreadable = 0;
      final raws =
          shared ?? [for (final file in picked) await file.readAsBytes()];
      for (final raw in raws) {
        if (looksLikePdf(raw)) continue;
        try {
          photos.add(await uprightPhotoAsync(raw));
        } catch (_) {
          // una foto illeggibile non ferma le altre
          unreadable++;
        }
      }
      if (!mounted) return;
      if (photos.isEmpty) {
        _toast(shared == null ? 'Scegli almeno una foto.' : 'Foto non lette.');
        return;
      }
      if (unreadable > 0) _toast('$unreadable foto non lette e saltate.');
      if (real != null) {
        final dpis = [
          for (final p in photos) photoDpi(p.width, p.height, real),
        ];
        final target = await _askPhotoDpi(
          dpis.reduce((a, b) => a < b ? a : b),
          dpis.reduce((a, b) => a > b ? a : b),
        );
        if (target == null || !mounted) return;
        if (target.isFinite) {
          final reduced = <UprightPhoto>[];
          for (final p in photos) {
            reduced.add(await reducePhotoDpiAsync(p.bytes, real, target));
          }
          photos = reduced;
        }
      }
      if (!mounted) return;
      final rects = layoutPhotosOnSheet(
        [for (final p in photos) (width: p.width, height: p.height)],
        sizeId.isEmpty ? null : sizeId,
        dpi: sizeId.isEmpty ? kSheetPhotoDpi : null,
      );
      final tab = DocumentTab.document(
        title: _nextUntitledTitle(),
        bytes: PdfBlankDocument.create(pageSize: PdfPageSize.a4),
        preferences: _prefs,
        initiallyDirty: true,
      );
      _readOnly = false;
      _addTab(tab, createdKind: 'Foto su un foglio');
      final session = tab.session;
      if (session == null) return;
      for (var i = 0; i < photos.length; i++) {
        final added =
            await session.addImageInRectAsync(0, rects[i], photos[i].bytes);
        if (!added && mounted) _toast('Foto ${i + 1} non aggiunta.');
      }
      // Controllo della misura, solo ora che le foto sono state inserite.
      if (real != null && mounted) {
        _toast(
          photosOnSheetReport(
              [for (final p in photos) (width: p.width, height: p.height)],
              rects,
              real),
          duration: const Duration(seconds: 10),
        );
      }
    } catch (e) {
      AppDevTools.instance
          .addLog('photos on one sheet failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Foto non aggiunte: ${openErrorSummary(e)}');
    }
  }

  /// Più foto in un PDF nuovo, una pagina per foto. Si scelgono le foto, si
  /// decide l'ordine trascinandole e il tipo di pagina (A4 o la misura della
  /// foto); il PDF si apre in una scheda nuova.
  Future<void> _photosToPdf() async {
    try {
      final picked = await _pickPhotoFiles();
      if (picked.isEmpty || !mounted) return;
      final items = <PhotoItem>[];
      for (final file in picked) {
        final raw = await file.readAsBytes();
        if (looksLikePdf(raw)) continue;
        items.add(PhotoItem(file.name, raw));
      }
      if (!mounted) return;
      if (items.isEmpty) {
        _toast('Scegli almeno una foto.');
        return;
      }
      final choice = await showPhotosToPdfDialog(context, items);
      if (choice == null || !mounted) return;
      _toast('Creo il PDF…', duration: const Duration(seconds: 6));
      final result = await photosToPdfAsync(
          [for (final p in choice.photos) p.bytes], choice.page);
      if (!mounted) return;
      _readOnly = false;
      _addTab(
          DocumentTab.document(
            title: _nextUntitledTitle(),
            bytes: result.bytes,
            preferences: _prefs,
            initiallyDirty: true,
          ),
          createdKind: 'Foto in PDF');
      if (result.skipped > 0) {
        _toast('${result.skipped} file non letti e saltati.');
      }
    } catch (e) {
      AppDevTools.instance
          .addLog('photos to PDF failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('PDF non creato: ${openErrorSummary(e)}');
    }
  }

  /// Un fumetto .cbz in un PDF nuovo, una pagina per immagine (nell'ordine dei
  /// nomi), che si apre in una scheda.
  Future<void> _openComic() async {
    try {
      final file = await pickComicFile();
      if (file == null || !mounted) return;
      _toast('Apro il fumetto…', duration: const Duration(seconds: 6));
      final result = await comicToPdfAsync(await file.readAsBytes());
      if (!mounted) return;
      _readOnly = false;
      _addTab(
          DocumentTab.document(
            title: comicTitleFor(file.name, result.info),
            bytes: result.bytes,
            preferences: _prefs,
          ),
          createdKind: 'Fumetto');
      if (result.skipped > 0) {
        _toast('${result.skipped} immagini non lette e saltate.');
      }
    } on FormatException catch (e) {
      if (mounted) _toast('Fumetto non aperto: ${e.message}.');
    } catch (e) {
      AppDevTools.instance
          .addLog('comic open failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Fumetto non aperto: ${openErrorSummary(e)}');
    }
  }

  /// Un libro .epub in un PDF nuovo di solo testo (titoli e paragrafi, un
  /// capitolo per volta su pagine A4), che si apre in una scheda.
  Future<void> _openEpub() async {
    try {
      final file = await pickEpubFile();
      if (file == null || !mounted) return;
      _toast('Apro il libro…', duration: const Duration(seconds: 6));
      final result = await epubToPdfAsync(await file.readAsBytes());
      if (!mounted) return;
      _readOnly = false;
      _addTab(
          DocumentTab.document(
            title: epubTitle(file.name),
            bytes: result.bytes,
            preferences: _prefs,
          ),
          createdKind: 'Libro');
    } on FormatException catch (e) {
      if (mounted) _toast('Libro non aperto: ${e.message}.');
    } catch (e) {
      AppDevTools.instance
          .addLog('epub open failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Libro non aperto: ${openErrorSummary(e)}');
    }
  }

  /// Un file di testo Markdown (.md) in un PDF nuovo (titoli, elenchi e
  /// paragrafi su pagine A4), che si apre in una scheda.
  Future<void> _openMarkdown() async {
    try {
      final file = await pickMarkdownFile();
      if (file == null || !mounted) return;
      await _openMarkdownBytes(await file.readAsBytes(), file.name);
    } on FormatException catch (e) {
      if (mounted) _toast('Testo non aperto: ${e.message}.');
    } catch (e) {
      AppDevTools.instance
          .addLog('markdown open failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Testo non aperto: ${openErrorSummary(e)}');
    }
  }

  /// Il testo Markdown [bytes] di un file chiamato [name] in un PDF nuovo, in
  /// una scheda. Lancia [FormatException] se il file non ha testo.
  Future<void> _openMarkdownBytes(Uint8List bytes, String name) async {
    _toast('Apro il testo…', duration: const Duration(seconds: 6));
    final result = await markdownToPdfAsync(bytes);
    if (!mounted) return;
    _readOnly = false;
    // Senza .md nel nome (WhatsApp dà "DOC-...-WA0000") si usa il primo titolo.
    final heading = result.title;
    final title =
        !isMarkdownFileName(name) && heading != null && heading.isNotEmpty
            ? '${heading.length > 60 ? heading.substring(0, 60) : heading}.pdf'
            : markdownTitle(name);
    _addTab(
        DocumentTab.document(
          title: title,
          bytes: result.bytes,
          preferences: _prefs,
        ),
        createdKind: 'Testo');
  }

  /// Un file .md che il sistema ha passato all'app ("Apri con", condividi).
  Future<void> _openIncomingMarkdown(IncomingFile file) async {
    try {
      final bytes = file.bytes ?? await XFile(file.path!).readAsBytes();
      await _openMarkdownBytes(bytes, file.name);
    } on FormatException catch (e) {
      if (mounted) _toast('Testo non aperto: ${e.message}.');
    } catch (e) {
      AppDevTools.instance
          .addLog('markdown incoming failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Testo non aperto: ${openErrorSummary(e)}');
    }
  }

  /// Parti di pagine di uno o più PDF, messe su fogli A4 in un PDF nuovo che
  /// si apre in una scheda.
  Future<void> _composeSheet() async {
    try {
      // I PDF già aperti nelle schede si offrono come sorgenti: l'ultima
      // versione (anche non salvata), senza passare da un file.
      final open = [
        for (final tab in _tabs)
          if (tab.session case final session?)
            OpenSheetSource(
              name: tab.title,
              page: tab.viewer?.currentPage ?? 0,
              load: () {
                session.finishInk();
                final bytes = Uint8List.fromList(session.bytes);
                return (
                  bytes: bytes,
                  document: session.document.openAppended(bytes),
                );
              },
            ),
      ];
      final result = await showComposeSheet(context, openSources: open);
      if (result == null || !mounted) return;
      _readOnly = false;
      final tab = DocumentTab.document(
        title: _nextUntitledTitle(),
        bytes: result.bytes,
        preferences: _prefs,
        initiallyDirty: true,
      );
      _addTab(tab, createdKind: 'Foglio composto');
      // "Crea e stampa": subito la stampa del foglio appena composto.
      if (result.print) unawaited(_print(tab));
    } catch (e) {
      AppDevTools.instance
          .addLog('compose sheet failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Foglio non creato: ${openErrorSummary(e)}');
    }
  }

  /// Riceve una pagina da uno scanner di rete (eSCL) e la mette in un
  /// foglio A4: nel documento aperto, dopo la pagina in vista, oppure in un
  /// documento nuovo.
  Future<void> _importFromScanner() async {
    final settings = await askScannerSettings(context);
    if (settings == null || settings.address.isEmpty || !mounted) return;
    _toast('Scansione in corso…', duration: const Duration(seconds: 6));
    try {
      final jpeg =
          await EsclScanner.scanA4(settings.address, dpi: settings.dpi);
      final pdf = PdfImageDocument.fromImageBytes(
        [jpeg],
        dpi: settings.dpi.toDouble(),
        pageSize: PdfPageSize.a4,
        fit: PdfImageFit.contain,
      );
      if (!mounted) return;
      final tab = _active;
      final session = tab?.session;
      if (tab != null && session != null && !_readOnly) {
        final at = (tab.viewer?.currentPage ?? 0) + 1;
        session.insertPagesFromBytes(pdf, at: at);
        _revealInsertedPage(at);
      } else {
        _readOnly = false;
        _addTab(
            DocumentTab.document(
              title: _nextScanTitle(),
              bytes: pdf,
              preferences: _prefs,
              initiallyDirty: true,
            ),
            createdKind: 'Da scanner');
      }
    } catch (e) {
      AppDevTools.instance
          .addLog('scanner import failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('Scanner: ${openErrorSummary(e)}');
    }
  }

  void _newWindow() {
    final open = widget.onNewWindow;
    if (open == null) return;
    if (!open(context)) {
      _toast(appL10n(context).editorUnableToOpenNewWindow);
    }
  }

  /// True while a device scan is up. The platform scanner runs one session at a
  /// time - a second request while the camera is open comes straight back as an
  /// error ("Another scan is already running") - so a second tap no-ops instead
  /// of turning into a failure toast.
  bool _scanInFlight = false;

  /// Runs the device scanner. Null means "no pages": cancelled, unavailable, or
  /// failed - a failure has already been logged and toasted by the time this
  /// returns, so callers just stop. Full platform diagnostics stay in DevTools;
  /// the transient user message never exposes exception types or native error
  /// plumbing.
  Future<Uint8List?> _runScan() async {
    final scan = _documentScanner;
    if (scan == null) {
      AppLog.instance.error('Scansione',
          'Non disponibile su questo sistema (${kIsWeb ? 'web' : defaultTargetPlatform.name})');
      if (mounted) {
        _toast('La scansione con la fotocamera non è ancora disponibile su '
            'questo sistema.');
      }
      return null;
    }
    if (_scanInFlight) return null;
    _scanInFlight = true;
    try {
      return await scan();
    } catch (e) {
      AppDevTools.instance.addLog('scan failed: $e', level: DevLogLevel.error);
      if (mounted) {
        _toast(appL10n(context).editorScanFailed);
      }
      return null;
    } finally {
      _scanInFlight = false;
    }
  }

  /// Scans a document with the device camera (mobile/tablet only) and opens
  /// the captured pages as a new tab. The scanner returns the pages as a PDF;
  /// a cancelled scan is a silent no-op, a failed one toasts.
  Future<void> _newDocumentFromScan() async {
    final bytes = await _runScan();
    if (!mounted || bytes == null) return;
    final tab = DocumentTab.document(
      title: _nextScanTitle(),
      bytes: bytes,
      preferences: _prefs,
      initiallyDirty: true,
    );
    _readOnly = false;
    _addTab(tab, createdKind: 'Scansione');
  }

  /// Scans a document (mobile/tablet only) and inserts its pages into [tab]'s
  /// edit session, after the page currently in view. One undoable step.
  Future<void> _insertScan(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    final bytes = await _runScan();
    if (!mounted || bytes == null) return;
    final insertedAt = (tab.viewer?.currentPage ?? 0) + 1;
    try {
      session.insertPagesFromBytes(bytes, at: insertedAt);
    } catch (e) {
      AppDevTools.instance
          .addLog('scan insert failed: $e', level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorScanFailed);
      return;
    }
    // Reveal the first inserted page. The revision swap rebuilds the viewer and
    // a geometry-changing revision resets its scroll to the top in a post-frame
    // callback, so navigate after two frames - once the new page metrics and
    // that reset have both landed (mirrors the thumbnail insert/paste flow).
    final viewer = tab.viewer;
    if (viewer != null) {
      unawaited(() async {
        await SchedulerBinding.instance.endOfFrame;
        await SchedulerBinding.instance.endOfFrame;
        await viewer.jumpToPage(insertedAt);
      }());
    }
    if (mounted) _toast(appL10n(context).editorInsertedScan);
  }

  /// Opens a file the OS handed us (association, share, launch arg).
  ///
  /// The document lands at the end of the strip and becomes the active tab -
  /// it is the one the user just asked for. Startup restore keeps out of its
  /// way (see [_addTab]), so this holds however the two race.
  ///
  /// If a tab already holds this exact path, focus it instead of opening a
  /// duplicate: re-opening an already-open document from the OS should
  /// surface the existing tab, not stack copies.
  /// When that existing tab is one startup restore put back, it moves to the
  /// end: the user opened this file, so it belongs exactly where it would
  /// have landed had the OS beaten restore to it.
  /// Richiesta in corso di un'altra app e, se ne e' arrivata un'altra nel
  /// frattempo, la piu' recente.
  bool _incomingRunning = false;
  List<IncomingFile>? _incomingNewest;

  /// File che un'altra app chiede di aprire: una richiesta alla volta e vince
  /// l'ultima. Se mentre se ne apre una ne arriva un'altra, i documenti aperti
  /// dalla prima (non modificati) si chiudono e resta solo l'ultimo file
  /// richiesto, in primo piano.
  Future<void> _onIncoming(List<IncomingFile> files) async {
    if (files.isEmpty) return;
    // Menu, Home, Impostazioni, Aggiornamenti o un pannello aperto
    // coprirebbero il file appena arrivato: si torna al documento.
    Navigator.of(context, rootNavigator: true)
        .popUntil((route) => route.isFirst);
    if (_incomingRunning) {
      _incomingNewest = files;
      return;
    }
    _incomingRunning = true;
    try {
      var current = files;
      while (mounted) {
        final before = List<DocumentTab>.of(_tabs);
        await _openIncomingBatch(current);
        final next = _incomingNewest;
        _incomingNewest = null;
        if (next == null || !mounted) break;
        final superseded = [
          for (final tab in _tabs)
            if (!before.contains(tab) && !tab.isDirty) tab,
        ];
        if (superseded.isNotEmpty) {
          AppLog.instance.info('File in arrivo',
              'Richiesta piu\' recente: chiuso "${superseded.map((t) => t.title).join('", "')}"');
          _removeTabs(superseded);
        }
        current = next;
      }
    } finally {
      _incomingRunning = false;
    }
  }

  Future<void> _openIncoming(IncomingFile file) async {
    final received = file.bytes;
    if (received != null && received.isEmpty) {
      AppLog.instance.info(
          'File in arrivo', '"${file.name}" e\' vuoto: non si apre');
      if (mounted) {
        _toast('Il file "${file.name}" e\' vuoto o non si puo\' leggere');
      }
      return;
    }
    final incomingBytes = file.bytes;
    if (incomingBytes != null
        ? (isMarkdownFileName(file.name) ||
            looksLikeMarkdownText(incomingBytes))
        : (file.path != null && isMarkdownFileName(file.name))) {
      await _openIncomingMarkdown(file);
      return;
    }
    final path = file.path;
    if (path != null && path.isNotEmpty) {
      final existing = _tabs.indexWhere((t) => t.originPath == path);
      if (existing != -1) {
        final tab = _tabs[existing];
        // Opening a restored document from the OS is an explicit request to
        // bring it to the front of the strip, even if background restore has
        // already materialized it.
        final move = existing < _restoredTabs;
        final bookmarkChanged =
            file.bookmark != null && file.bookmark != tab.originBookmark;
        if (file.bookmark != null) tab.originBookmark = file.bookmark;
        setState(() => _tabSet.focusOpened(tab, moveRestoredToEnd: true));
        if (move || bookmarkChanged) unawaited(_persistSession());
        await _recents.add(
          title: tab.title,
          path: path,
          cachePath: tab.cachePath,
          bookmark: tab.originBookmark,
          uri: tab.originUri,
        );
        return;
      }
    }
    // An OS-handed file with a real path opens progressively; one delivered as
    // raw bytes (Android content://, web handle) is already fully in memory.
    if (file.bytes == null &&
        !isImageFileName(file.name) &&
        !isOfficeFileName(file.name) &&
        progressiveOpenSupported(file.path)) {
      await _openProgressive(
          title: file.name, path: file.path!, bookmark: file.bookmark);
      return;
    }
    await _openLoadedBytes(
      file.bytes == null
          ? readPdfAtPath(file.path!, bookmark: file.bookmark)
          : Future<Uint8List>.value(file.bytes!),
      title: file.name,
      originPath: file.path,
      originBookmark: file.bookmark,
    );
  }

  /// Una foto condivisa da un'altra app: arrivata con la condivisione, con i
  /// byte in mano, e non e' un PDF. Si riconosce dal nome o, se manca, dai
  /// primi byte.
  bool _isSharedPhoto(IncomingFile file) {
    final bytes = file.bytes;
    if (!file.shared || bytes == null || looksLikePdf(bytes)) return false;
    return isImageFileName(file.name) || looksLikeImageBytes(bytes);
  }

  /// Opens a batch of files the OS handed over together. A single file opens
  /// as before; several - a multi-file "Open with" from a file manager - ask
  /// whether to open each in its own tab or combine them into one new
  /// document. Files from the OS's "Combine with DartPDF" entry skip that
  /// question: the dialog only asks for their order.
  Future<void> _openIncomingBatch(List<IncomingFile> files) async {
    final seen = <String>{};
    files = [
      for (final file in files)
        if (file.path == null || seen.add(file.path!)) file,
    ];
    if (!mounted || files.isEmpty) return;
    _openedFromOutside = true;
    // Foto condivise da un'altra app (anche una sola): finiscono su un foglio
    // PDF come immagini che si spostano e si ridimensionano, alla misura scelta.
    if (files.every(_isSharedPhoto)) {
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted) return;
      await _photosOnOneSheet(shared: [for (final file in files) file.bytes!]);
      return;
    }
    if (files.length == 1) {
      await _openIncoming(files.single);
      return;
    }
    // Linux launch files arrive from initState, before a dialog can be shown.
    await SchedulerBinding.instance.endOfFrame;
    if (!mounted) return;
    final choice = await showIncomingFilesDialog(context, files,
        combineOnly: files.any((file) => file.combine));
    if (choice == null || !mounted) return;
    if (choice.action == IncomingFilesAction.combine) {
      await _combineIncoming(choice.files, perSheet: choice.perSheet);
      return;
    }
    for (final file in choice.files) {
      if (!mounted) return;
      await _openIncoming(file);
    }
  }

  /// Converte un file Office in PDF (vedi [officeToPdfBytes]).
  Future<Uint8List> _convertOffice(Uint8List bytes, String name, String ext) =>
      officeToPdfBytes(bytes, name, ext,
          askEngine: (isWord) => proponiMotore(context, isWord));

  /// I byte di un file da unire, come PDF: i file Office e le foto si
  /// convertono, un PDF resta com'e'.
  Future<Uint8List> _asPdfBytes(Uint8List bytes, String name) async {
    if (looksLikePdf(bytes)) return bytes;
    final ext = officeExtensionOf(bytes, name);
    if (ext != null) return _convertOffice(bytes, name, ext);
    if (looksLikeImageBytes(bytes)) {
      return imageBytesToPdfAsync(bytes, sizeId: kAutoPhotoSize);
    }
    return bytes;
  }

  /// Combines [files], in order, into one new unsaved document. Its first
  /// Save asks where to write it, so none of the sources is overwritten.
  Future<void> _combineIncoming(List<IncomingFile> files,
      {int perSheet = 1}) async {
    final titles = {for (final tab in _tabs) tab.title};
    var title = 'Combined.pdf';
    for (var n = 2; titles.contains(title); n++) {
      title = 'Combined $n.pdf';
    }
    final loading = _openLoading(title);
    try {
      final merged = await combinePdfs(
          await Future.wait([
            for (final file in files)
              (file.bytes != null
                      ? Future<Uint8List>.value(file.bytes!)
                      : readPdfAtPath(file.path!, bookmark: file.bookmark))
                  .then((b) => _asPdfBytes(b, file.name)),
          ]),
          perSheet: perSheet,
          titles: [for (final file in files) file.name]);
      if (!mounted) return;
      final tab = DocumentTab.document(
        title: title,
        bytes: merged,
        preferences: _prefs,
        initiallyDirty: true,
      );
      // Like New: the result is a document to edit and save.
      if (_replaceLoadingTab(loading, tab)) setState(() => _readOnly = false);
    } catch (e) {
      if (!mounted) return;
      _replaceLoadingTab(
        loading,
        DocumentTab.error(title: title, error: _openFailureDetail(title, e)),
      );
    }
  }

  /// Handles PDFs dropped onto the window (desktop and web). Non-PDFs are
  /// ignored. A drop onto the page thumbnails (the strip or the full-area
  /// grid) inserts the pages at the marked position - the drop point picked
  /// the answer, so there's nothing to ask. Anywhere else, with an editable
  /// document already open, the drop offers a choice - open each PDF in its
  /// own tab, or append their pages to the current document; with nothing
  /// open (or in read-only mode) each PDF just opens in its own tab.
  Future<void> _onFilesDropped(DropDoneDetails details) async {
    final pdfs = [
      for (final item in details.files)
        if (item.name.toLowerCase().endsWith('.pdf')) item,
    ];
    // Read the drop slot before clearing the drag: the panels answer from
    // their live geometry, which the clear repaints away.
    final at = _thumbnailDrop.indexAt(details.globalPosition);
    _thumbnailDrop.endDrag();
    final exchange = [
      for (final item in details.files)
        if (_isFormDataFileName(item.name)) item,
    ];
    if (exchange.isNotEmpty) await _onFormDataFilesDropped(exchange);
    if (pdfs.isEmpty || !mounted) return;

    final tab = _active;
    final session = tab?.session;
    if (session != null && !_readOnly) {
      if (at != null) {
        await _insertDropped(pdfs, session, tab!.title, at: at);
        return;
      }
      final action = await _promptDropAction(pdfs.length, tab!.title);
      if (action == null || !mounted) return; // cancelled / disposed
      if (action == _DropAction.insert) {
        // the drop picked the files; the insert dialog picks where and how
        final files = await _readInsertFiles([
          for (final item in pdfs) (name: item.name, read: item.readAsBytes),
        ]);
        if (!mounted) return;
        if (files.isEmpty) {
          _toast(appL10n(context).editorCouldNotInsertDropped(pdfs.length));
          return;
        }
        await _insertDocument(tab, files: files);
        return;
      }
    }
    await _openDropped(pdfs);
  }

  static bool _isFormDataFileName(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.fdf') ||
        lower.endsWith('.xfdf') ||
        lower.endsWith('.xdp');
  }

  /// Handles dropped the reference viewer exchange files: an XDP package opens in its own
  /// tab (as the PDF it embeds, data filled in); FDF/XFDF form data and
  /// comments import into the document that was active when they were
  /// dropped, when it is editable - with nothing to import into they are
  /// ignored, like any other non-PDF drop.
  Future<void> _onFormDataFilesDropped(List<DropItem> items) async {
    final target = _active;
    final xdps = [
      for (final item in items)
        if (item.name.toLowerCase().endsWith('.xdp')) item,
    ];
    if (xdps.isNotEmpty) await _openDropped(xdps);
    for (final item in items) {
      if (xdps.contains(item)) continue;
      if (!mounted || _readOnly || target == null) return;
      if (target.session == null || !_tabs.contains(target)) return;
      final Uint8List bytes;
      try {
        bytes = await item.readAsBytes();
      } catch (e) {
        if (mounted) {
          _toast(appL10n(context)
              .editorCouldNotImportFormData(item.name, openErrorSummary(e)));
        }
        continue;
      }
      if (!mounted) return;
      _applyFormDataFile(target, item.name, bytes);
    }
  }

  /// Tracks a file drag across the window so the thumbnail panels can mark
  /// where a drop would insert the pages.
  void _onDragMoved(Offset globalPosition) {
    final over = _thumbnailDrop.dragOver(globalPosition) != null;
    if (over == _draggingOverThumbnails && _dragging) return;
    setState(() {
      _dragging = true;
      _draggingOverThumbnails = over;
    });
  }

  /// The drag left the window (or ended): drop the hint and the marker.
  void _onDragEnded() {
    _thumbnailDrop.endDrag();
    setState(() {
      _dragging = false;
      _draggingOverThumbnails = false;
    });
  }

  /// Opens each dropped [pdfs] item in its own tab.
  Future<void> _openDropped(List<DropItem> pdfs) async {
    // Dropping a batch: parse only the tab that ends up active, deferring the
    // rest until they're visited (see _materializeDeferred).
    final defer = pdfs.length > 1;
    // desktop_drop exposes a real path on desktop; on web it's a blob ref
    // we don't treat as a writable origin.
    String? pathOf(DropItem item) =>
        (!kIsWeb && item.path.isNotEmpty) ? item.path : null;
    final placeholders = _openLoadingBatch([
      for (final item in pdfs) (title: item.name, originPath: pathOf(item)),
    ]);
    for (var i = 0; i < pdfs.length; i++) {
      final item = pdfs[i];
      final loading = placeholders[i];
      if (!mounted) return;
      if (!_tabs.contains(loading)) continue;
      final path = pathOf(item);
      final bookmark = await securityBookmarkForPath(path);
      if (!defer &&
          progressiveOpenSupported(path) &&
          !isOfficeFileName(item.name) &&
          !item.name.toLowerCase().endsWith('.xdp')) {
        await _openProgressive(
            title: item.name, path: path!, bookmark: bookmark, into: loading);
      } else {
        await _openLoadedBytes(
          item.readAsBytes(),
          title: item.name,
          originPath: path,
          originBookmark: bookmark,
          defer: defer,
          into: loading,
        );
      }
    }
  }

  /// Inserts the pages of each dropped PDF into the active document's edit
  /// session, in drop order: at page [at] when the drop landed on a
  /// thumbnail panel, appended at the end otherwise. Unreadable files are
  /// skipped and reported; the result is one undoable step per inserted
  /// file. A positioned insert scrolls the viewer to the first new page.
  Future<void> _insertDropped(
      List<DropItem> pdfs, PdfEditingController session, String title,
      {int? at}) async {
    var inserted = 0;
    // each file lands after the ones already inserted, so a multi-file drop
    // keeps its order
    var next = at;
    final failed = <String>[];
    for (final item in pdfs) {
      try {
        final bytes = await item.readAsBytes();
        final before = session.document.pageCount;
        session.insertPagesFromBytes(bytes, at: next);
        if (next != null) next += session.document.pageCount - before;
        inserted++;
      } catch (e) {
        AppDevTools.instance.addLog('insert failed: ${item.name} - $e',
            level: DevLogLevel.error);
        failed.add(item.name);
      }
    }
    if (!mounted) return;
    if (at != null && inserted > 0) _revealInsertedPage(at);
    if (inserted == 0) {
      _toast(appL10n(context).editorCouldNotInsertDropped(pdfs.length));
    } else if (failed.isEmpty) {
      _toast(appL10n(context).editorInsertedIntoTitle(inserted, title));
    } else {
      _toast(appL10n(context)
          .editorInsertedButFailed(inserted, failed.join(', ')));
    }
  }

  /// The menu counterpart to dropping a PDF on a thumbnail: pick one or more
  /// PDFs (unless [files] were already dropped), choose page ranges,
  /// placement, interleave and bookmarks in the insert-pages dialog, retain
  /// this tab's identity, and reveal the imported pages.
  Future<void> _insertDocument(DocumentTab tab,
      {List<PdfInsertFile> files = const []}) async {
    final session = tab.session;
    if (session == null || _readOnly) return;
    final l10n = appL10n(context);
    final failure = pdfL10n(context).thumbInsertFileFailed;
    try {
      final result = await pdfInsertPagesInteractively(
        context,
        controller: session,
        pickFiles: _pickInsertFiles,
        initialFiles: files,
        currentPage: tab.viewer?.currentPage ?? 0,
      );
      if (result == null || !mounted || !containsTab(tab)) return;
      if (identical(_active, tab)) _revealInsertedPage(result.pages.first);
      _toast(l10n.editorInsertedIntoTitle(result.files, tab.title));
    } catch (e) {
      AppDevTools.instance
          .addLog('insert document failed: $e', level: DevLogLevel.error);
      if (mounted) _toast('$failure ${openErrorSummary(e)}');
    }
  }

  /// Picks PDFs for the insert-pages dialog. A file that can't be read is
  /// logged and left out rather than failing the whole pick.
  Future<List<PdfInsertFile>> _pickInsertFiles() async {
    final picked = await pickPdfFiles(appL10n(context).fileTypePdf);
    return _readInsertFiles([
      for (final file in picked) (name: file.name, read: file.readAsBytes),
    ]);
  }

  Future<List<PdfInsertFile>> _readInsertFiles(
      List<({String name, Future<Uint8List> Function() read})> files) async {
    final out = <PdfInsertFile>[];
    for (final file in files) {
      try {
        out.add(PdfInsertFile(file.name, await file.read()));
      } catch (e) {
        AppDevTools.instance.addLog('insert read failed: ${file.name} - $e',
            level: DevLogLevel.error);
      }
    }
    return out;
  }

  /// Scrolls the active viewer to [index] - the first page a positioned
  /// insert just added. The revision swap rebuilds the viewer and a
  /// geometry-changing revision resets its scroll in a post-frame callback,
  /// so navigate after two frames, once both have landed (the same route the
  /// thumbnail strip's insert/paste takes).
  void _revealInsertedPage(int index) {
    final viewer = _active?.viewer;
    if (viewer == null) return;
    unawaited(() async {
      await SchedulerBinding.instance.endOfFrame;
      await SchedulerBinding.instance.endOfFrame;
      await viewer.jumpToPage(index);
    }());
  }

  /// Asks whether dropped PDFs (with a document already open) should open in
  /// new tabs or have their pages inserted into the current document. Returns
  /// null when cancelled.
  Future<_DropAction?> _promptDropAction(int count, String title) {
    return showPdfDialog<_DropAction>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('drop-action-dialog'),
        title: Text(appL10n(context).editorAddDroppedTitle(count)),
        content: Text(appL10n(context).editorAddDroppedMessage(count, title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(appL10n(context).cancel),
          ),
          TextButton(
            key: const ValueKey('drop-action-open'),
            onPressed: () => Navigator.of(context).pop(_DropAction.open),
            child: Text(appL10n(context).editorOpenInNewTab(count)),
          ),
          PdfDialogSubmit.action(
              onSubmit: () => Navigator.of(context).pop(_DropAction.insert),
              child: FilledButton(
                key: const ValueKey('drop-action-insert'),
                onPressed: () => Navigator.of(context).pop(_DropAction.insert),
                child: Text(appL10n(context).editorInsertPages),
              )),
        ],
      ),
    );
  }

  Future<void> _openRecent(RecentFile entry) async {
    final readPath = entry.readPath;
    if (readPath == null) {
      // No usable source (web): fall back to a fresh pick.
      await _pickAndOpen();
      return;
    }
    // Gia' aperto: si va alla sua scheda. Con l'indirizzo del file (Android) e
    // senza modifiche si rilegge il file vero e la scheda vecchia si chiude.
    final twins = _tabs
        .where((t) => _isDocument(t,
            path: entry.path, cachePath: entry.cachePath, uri: entry.uri))
        .toList();
    final reread = entry.uri != null && supportsMobileInPlaceSave;
    if (twins.isNotEmpty && (!reread || twins.any((t) => t.isDirty))) {
      final keep =
          twins.firstWhere((t) => t.isDirty, orElse: () => twins.first);
      setState(() => _activeIndex = _tabs.indexOf(keep));
      unawaited(_persistSession());
      await _recents.add(
          title: entry.title,
          path: entry.path,
          cachePath: entry.cachePath,
          bookmark: entry.bookmark,
          uri: entry.uri);
      return;
    }
    // Desktop reopens by its writable origin; a mobile entry reads back its
    // private snapshot but has no origin, so saves there still go save-as.
    final originPath = entry.path;
    // A desktop origin reopens progressively - the whole point of #359 is the
    // big cloud-synced file that took tens of seconds to reopen whole.
    if (progressiveOpenSupported(originPath)) {
      await _openProgressive(
        title: entry.title,
        path: originPath!,
        bookmark: entry.bookmark,
        cachePath: entry.cachePath,
        onOpenFailed: (_) {
          // il registro dei recenti si svuota solo a richiesta dell'utente
          _pruneRecentCache();
          _toast(appL10n(context)
              .editorCouldNotReopen(pdfDisplayName(entry.title)));
          return true;
        },
      );
      return;
    }
    final loading = _openLoading(
      entry.title,
      originPath: originPath,
      originBookmark: entry.bookmark,
      cachePath: entry.cachePath,
    );
    loading.originUri = entry.uri;
    try {
      // Con l'indirizzo del file (Android) si rilegge il file vero, che puo'
      // essere cambiato da fuori; se non si legge, resta la copia privata.
      Uint8List? bytes;
      var fromOriginal = false;
      if (entry.uri != null && supportsMobileInPlaceSave) {
        try {
          bytes = await readMobileUri(entry.uri!);
          fromOriginal = true;
        } catch (e) {
          AppDevTools.instance.addLog(
              'recent: file originale non leggibile, uso la copia - $e',
              level: DevLogLevel.info);
        }
      }
      bytes ??= await readPdfAtPath(readPath, bookmark: entry.bookmark);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final reopened = DocumentTab.document(
        title: entry.title,
        bytes: bytes,
        preferences: _prefs,
        originPath: originPath,
        originBookmark: entry.bookmark,
        cachePath: entry.cachePath,
      );
      final opened = _replaceLoadingTab(loading, reopened);
      if (opened) {
        if (twins.isNotEmpty) unawaited(_closeTabs(twins));
        if (fromOriginal) {
          // La copia privata si aggiorna con quello che e' stato appena letto.
          unawaited(_snapshotOpenedDocument(reopened, bytes));
        }
        _recents.add(
            title: entry.title,
            path: originPath,
            cachePath: entry.cachePath,
            bookmark: entry.bookmark,
            uri: entry.uri);
      }
    } catch (e) {
      if (originPath == null && entry.cachePath != null) {
        await _recents.updateCachedAvailability({entry.cachePath!}, {});
      }
      _pruneRecentCache();
      if (!mounted) return;
      AppDevTools.instance.addLog(
        'recent open failed: ${entry.title} - $e',
        level: DevLogLevel.error,
      );
      await _closeTabs([loading]);
      if (!mounted) return;
      _toast(
          appL10n(context).editorCouldNotReopen(pdfDisplayName(entry.title)));
    }
  }

  /// Opens a recent entry in a second native window (its context menu's
  /// "Open in new window"). Null when this host has no multi-window opener, so
  /// the menu item hides rather than failing on use.
  void Function(RecentFile entry)? get _openRecentInNewWindow =>
      widget.onNewWindow == null
          ? null
          : (entry) => unawaited(_openRecentInNewWindowAsync(entry));

  /// Reads the entry and hands it to a fresh window. A new window takes a
  /// document by handoff (bytes in hand), so unlike [_openRecent] this can't
  /// open progressively; the read failure path mirrors it - the entry is
  /// dropped from recents, since the source it names is gone.
  Future<void> _openRecentInNewWindowAsync(RecentFile entry) async {
    final open = widget.onNewWindow;
    final readPath = entry.readPath;
    if (open == null || readPath == null) return;
    final Uint8List bytes;
    try {
      bytes = await readPdfAtPath(readPath, bookmark: entry.bookmark);
    } catch (e) {
      AppDevTools.instance.addLog(
        'recent open in new window failed: ${entry.title} - $e',
        level: DevLogLevel.error,
      );
      if (entry.path == null && entry.cachePath != null) {
        await _recents.updateCachedAvailability({entry.cachePath!}, {});
      }
      _pruneRecentCache();
      if (!mounted) return;
      _toast(
          appL10n(context).editorCouldNotReopen(pdfDisplayName(entry.title)));
      return;
    }
    if (!mounted) return;
    final opened = open(
      context,
      document: DocumentHandoff(
        bytes: bytes,
        title: entry.title,
        // Untouched since the read: the new window starts clean, not dirty.
        savedLength: bytes.length,
        originPath: entry.path,
        originBookmark: entry.bookmark,
        cachePath: entry.cachePath,
      ),
    );
    if (!opened) {
      _toast(appL10n(context).editorUnableToOpenNewWindow);
      return;
    }
    // The document is open (elsewhere), so it belongs at the front of the
    // shared recents exactly as an in-window open would put it.
    await _recents.add(
        title: entry.title,
        path: entry.path,
        cachePath: entry.cachePath,
        bookmark: entry.bookmark);
  }

  /// "Aperto il 16/12/2026 alle 08:48": l'ultima apertura del file.
  String _recentOpenedLabel(RecentFile entry) {
    if (entry.openedAt <= 0) return entry.path ?? '';
    final d = DateTime.fromMillisecondsSinceEpoch(entry.openedAt);
    String two(int n) => n.toString().padLeft(2, '0');
    return 'Aperto il ${two(d.day)}/${two(d.month)}/${d.year} '
        'alle ${two(d.hour)}:${two(d.minute)}';
  }

  List<RecentFile> _recentMenuEntries() {
    return _availableRecentEntries().take(_maxRecentMenuItems).toList();
  }

  List<RecentFile> _availableRecentEntries() {
    return List<RecentFile>.of(_recents.items);
  }

  void _showRecentFiles() {
    unawaited(Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RecentFilesScreen(
          recents: _recents,
          thumbnails: _recentThumbnails,
          onOpenRecent: (entry) => unawaited(_openRecent(entry)),
          onOpenRecentInNewWindow: _openRecentInNewWindow,
        ),
      ),
    ));
  }

  void _openMostRecent() {
    final recents = _recentMenuEntries();
    if (recents.isEmpty) {
      _toast(appL10n(context).editorNoRecentFiles);
      return;
    }
    unawaited(_openRecent(recents.first));
  }

  /// Opens a second PDF and compares it against the active document. The
  /// active document is the "before".
  Future<void> _compareWith() async {
    final tab = _active;
    final current = tab?.session?.bytes;
    if (current == null) return;
    final l10n = appL10n(context);
    try {
      final other = await pickPdfBytes(l10n.fileTypePdf);
      if (other == null) return;
      setState(() {
        _tabSet.add(DocumentTab.comparison(
          title: l10n.editorCompareTitle(tab!.title),
          before: current,
          after: other,
        ));
      });
    } catch (e) {
      _openError(l10n.editorCompareFailedTitle,
          l10n.editorCouldNotOpenSecond(openErrorSummary(e)));
    }
  }

  /// Adds an invisible, selectable/searchable OCR text layer over the active
  /// document, running entirely on-device (pdf_ocr_ondevice). The model
  /// downloads once on first use; OCR runs in the open app (progress in
  /// the app bar, cancellable) so the user keeps interacting with the PDF.
  /// The result opens in a new tab; the original is left untouched.
  void _recoverOcr() {
    unawaited(_ocr.recover(context, onToast: (message) {
      if (mounted) _toast(message);
    }, onComplete: (result, title) {
      // Il lavoro ripreso finisce spesso dopo che l'utente ha aperto altro:
      // il risultato non deve portarlo via da quel file.
      if (mounted) unawaited(_openOcrResult(result, title, background: true));
    }));
  }

  Future<void> _openOcrResult(Uint8List result, String title,
      {bool background = false}) async {
    final tab = _openBytes(result, ocrResultTitle(appL10n(context), title),
        background: background);
    await _snapshotOpenedDocument(tab, result);
    await _persistSession();
    // Never discard a completed job just because its tab was displayed. The
    // result stays recoverable until the replacement snapshot is saved.
    // Se la scheda e' stata chiusa mentre si salvava la copia, il risultato
    // e' stato consegnato e chiuso di proposito: va consumato lo stesso,
    // altrimenti al prossimo avvio la scheda si riaprirebbe da sola.
    final closedByUser = !_tabs.contains(tab);
    if (mounted && (tab.cachePath != null || closedByUser)) {
      await _ocr.acknowledgeResult(result);
    }
  }

  Future<void> _runOcr({bool fast = false, bool redo = false}) async {
    // Con un OCR gia' in corso, scegliere l'altro o "da capo" lo sostituisce.
    final restart = _ocr.isBusy && (redo || fast != FastOcr.selected);
    if (!_ocr.isBusy || redo) FastOcr.redo = redo;
    if (restart) {
      return _ocr.switchMode(fast: fast);
    }
    if (!OnDeviceOcr.isSupported) {
      AppLog.instance.error('OCR',
          'Non disponibile su questo sistema (${defaultTargetPlatform.name})');
      _toast('L\'OCR su questo sistema non è ancora disponibile.');
      return;
    }
    final tab = _active;
    final bytes = tab?.session?.bytes;
    if (tab == null || bytes == null) {
      _toast(appL10n(context).editorOpenDocBeforeOcr);
      return;
    }
    // Snapshot the title now - the source tab may be closed before OCR ends.
    final title = tab.title;
    final pageCount = tab.session!.document.pageCount;
    await _ocr.start(
      context,
      // A session byte view may be overwritten by undo + a later edit while
      // the first-use model prompt is open. Freeze the requested revision.
      bytes: Uint8List.fromList(bytes),
      title: title,
      fast: fast,
      onToast: (message) {
        if (mounted) _toast(message);
      },
      onComplete: (result) {
        if (mounted) {
          if (FastOcr.isSupported) _toast(FastOcr.report);
          if (!FastOcr.selected) {
            unawaited(_ocr.cache.markDone(result, pageCount));
          }
          unawaited(_openOcrResult(result, title));
        }
      },
    );
  }

  /// Automatic OCR: the first time an editable tab is shown, a scanned
  /// document ([documentNeedsOcr]) gets the same on-device OCR as the
  /// menu item, in the background - unless the user turned it off in Settings
  /// ([AutoOcrSetting]). Unlike the menu item, the text layer lands in the same
  /// tab as one undoable edit, so the document the user opened simply becomes
  /// searchable and selectable (and has a change to save).
  ///
  /// A tab passed over while another OCR job runs is checked again when that
  /// job ends. Read-only mode makes no edits, so it is skipped too.
  void _maybeAutoOcr(DocumentTab tab) {
    final controller = tab.session;
    if (tab.autoOcrChecked || controller == null || _readOnlyChoice) return;
    if (!OnDeviceOcr.isSupported) return;
    tab.autoOcrChecked = true;
    Future<void> avvia() async {
      await _autoOcr.load();
      if (!mounted || !_autoOcr.value) return;
      if (!_tabs.contains(tab) || tab.session != controller) return;
      if (_ocr.isBusy) {
        tab.autoOcrChecked = false;
        return;
      }
      if (!documentNeedsOcr(controller.document)) {
        AppLog.instance.info('OCR',
            '"${tab.title}": ha gia\' un livello di testo, OCR non necessario');
        return;
      }
      // Già letto in passato? Il testo si rimette subito dalla memoria, senza
      // rifare la scansione e senza far aspettare.
      if (!await _applyCachedOcr(tab, controller)) {
        AppLog.instance.info('OCR',
            '"${tab.title}": non in memoria (${controller.bytes.length} byte), parte la scansione');
        await _runAutoOcr(tab, controller);
      }
      // Another tab may have been passed over while this job ran.
      if (!mounted) return;
      if (_active case final active?) _maybeAutoOcr(active);
    }

    // A schermo spento non si disegna nulla: aspettando il prossimo disegno il
    // lavoro successivo non partiva fino alla riaccensione.
    final stato = WidgetsBinding.instance.lifecycleState;
    if (stato == AppLifecycleState.hidden ||
        stato == AppLifecycleState.paused) {
      scheduleMicrotask(() => unawaited(avvia()));
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(avvia()));
    }
  }

  void _maybeSuggestLineArt(DocumentTab tab) {
    final controller = tab.session;
    final previous = _lineArtSurveyTab;
    if (previous != null && !identical(previous, tab)) {
      _cancelLineArtSuggestion(retry: true);
    }
    if (tab.lineArtSurveyChecked || controller == null) return;
    if (controller.document.cos.isEncrypted ||
        controller.document.cos.populatedRanges != null ||
        controller.bytes.length < _lineArtSuggestionMinimumBytes) {
      return;
    }

    tab.lineArtSurveyChecked = true;
    _lineArtSurveyTab = tab;
    _lineArtSuggestionTimer = Timer(_lineArtSuggestionDelay, () {
      _lineArtSuggestionTimer = null;
      unawaited(_runLineArtSurvey(tab, controller));
    });
  }

  Future<void> _runLineArtSurvey(
    DocumentTab tab,
    PdfEditingController controller,
  ) async {
    if (!_canSuggestLineArt(tab, controller)) {
      tab.lineArtSurveyChecked = false;
      _clearLineArtSurveyTab(tab);
      return;
    }
    if (tab.autoOcrRunning) {
      tab.lineArtSurveyChecked = false;
      _clearLineArtSurveyTab(tab);
      return;
    }

    final bytes = Uint8List.fromList(controller.bytes);
    final revision = controller.revisionCount;
    final runner = widget.surveyLineArt;
    try {
      final int strokes;
      if (runner != null) {
        strokes = await runner(bytes);
      } else {
        final task = PdfLineArtSurveyTask.start(bytes);
        _lineArtSurveyTask = task;
        strokes = await task.result;
      }
      if (!_canSuggestLineArt(tab, controller) ||
          controller.revisionCount != revision) {
        tab.lineArtSurveyChecked = false;
        return;
      }
      if (strokes >= _lineArtSuggestionMinimumStrokes) {
        AppLog.instance.info('Line-art survey',
            '"${tab.title}": $strokes scan-like strokes found');
        final l10n = appL10n(context);
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(
            key: const ValueKey('line-art-size-suggestion'),
            content: Text(l10n.reduceSizeScannedLineArtSuggestion),
            behavior: SnackBarBehavior.floating,
            margin: pdfFloatingToastMargin(context),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              key: const ValueKey('line-art-size-suggestion-action'),
              label: l10n.editorMenuReduceFileSize,
              onPressed: () {
                if (!mounted || !_canSuggestLineArt(tab, controller)) return;
                unawaited(_reduceFileSize(
                  tab,
                  initialConvertScannedLineArt: true,
                ));
              },
            ),
          ));
      }
    } on PdfCompressionCancelledException {
      tab.lineArtSurveyChecked = false;
    } catch (error, stack) {
      AppLog.instance.error('Line-art survey', error, stack);
    } finally {
      _clearLineArtSurveyTab(tab);
    }
  }

  bool _canSuggestLineArt(
    DocumentTab tab,
    PdfEditingController controller,
  ) =>
      mounted &&
      _tabs.contains(tab) &&
      identical(_active, tab) &&
      identical(tab.session, controller) &&
      !controller.document.cos.isEncrypted &&
      controller.document.cos.populatedRanges == null;

  void _clearLineArtSurveyTab(DocumentTab tab) {
    if (!identical(_lineArtSurveyTab, tab)) return;
    _lineArtSurveyTask = null;
    _lineArtSurveyTab = null;
  }

  void _cancelLineArtSuggestion({required bool retry}) {
    _lineArtSuggestionTimer?.cancel();
    _lineArtSuggestionTimer = null;
    final tab = _lineArtSurveyTab;
    if (retry && tab != null) tab.lineArtSurveyChecked = false;
    _lineArtSurveyTab = null;
    final task = _lineArtSurveyTask;
    _lineArtSurveyTask = null;
    task?.cancel();
  }

  Future<void> _runAutoOcr(DocumentTab tab, PdfEditingController controller,
      {bool quiet = false}) async {
    final snapshot = OcrSessionSnapshot.of(controller);
    // A copy: after an undo, the next edit overwrites the session buffer
    // past that revision, and the job reads its snapshot lazily. Il tab la
    // tiene per poter riaprire il documento "senza OCR" dal menu.
    final original = Uint8List.fromList(controller.bytes);
    AppDevTools.instance.addLog('auto OCR: "${tab.title}" looks scanned');
    setState(() => tab.autoOcrRunning = true);
    try {
      await _ocr.start(
        context,
        bytes: original,
        title: tab.title,
        automatic: true,
        onToast: (message) {
          if (mounted && !quiet) _toast(message);
        },
        onRecognized: (spans) {
          if (!mounted || !_tabs.contains(tab) || tab.session != controller) {
            return;
          }
          // Un veloce da solo non si ricorda: alla riapertura si rilegge lento.
          final remember = !FastOcr.selected;
          if (spans.isEmpty) {
            tab.ocrDone = remember;
            return;
          }
          final l10n = appL10n(context);
          final written = applyOcrToSession(controller, snapshot, spans);
          if (written != null && remember) {
            tab.ocrDone = true;
            unawaited(_ocr.cache.markDone(
                controller.bytes, controller.document.pageCount));
          }
          if (written == null) {
            if (!quiet) _toast(l10n.ocrAutoDocumentChanged);
          } else if (written > 0) {
            tab.preOcrBytes = original;
            if (quiet) return;
            if (_autoOcr.offered) {
              _toast(l10n.ocrAutoResult);
            } else {
              unawaited(_offerAutoOcrChoice());
            }
          }
        },
      );
    } finally {
      if (mounted) {
        setState(() => tab.autoOcrRunning = false);
        if (identical(_active, tab)) _maybeSuggestLineArt(tab);
      }
    }
  }

  /// Se questo stesso file è già stato letto con l'OCR, rimette subito il testo
  /// riconosciuto (salvato in memoria) e dice che non serve rifare la
  /// scansione. Falso se il file non è in memoria: allora l'OCR parte.
  Future<bool> _applyCachedOcr(
      DocumentTab tab, PdfEditingController controller) async {
    // L'istantanea prima dell'attesa: se il documento cambia nel frattempo,
    // il testo non finisce sulle pagine sbagliate (vedi OcrSessionSnapshot).
    final snapshot = OcrSessionSnapshot.of(controller);
    final pageCount = controller.document.pageCount;
    // Prima il file identico, poi lo stesso documento con le tue modifiche.
    final spans = await _ocr.cache.loadQuietly(
          OcrCache.keyFor(controller.bytes),
          pageCount: pageCount,
        ) ??
        await _ocr.cache.loadQuietly(
          ocrStableKey(controller.bytes, pageCount),
          pageCount: pageCount,
        );
    // Anche una lettura senza testo vale come "già fatta": non si rifà.
    if (spans == null) return false;
    if (!mounted || !_tabs.contains(tab) || tab.session != controller) {
      return true;
    }
    final original = Uint8List.fromList(controller.bytes);
    final written = applyOcrToSession(controller, snapshot, spans);
    if (written != null && written > 0) tab.preOcrBytes = original;
    tab.ocrDone = true;
    AppDevTools.instance
        .addLog('OCR dalla memoria: "${tab.title}" (${written ?? 0} testi)');
    AppLog.instance.ok('OCR',
        '"${tab.title}": testo preso dalla memoria, scansione non rifatta (${written ?? 0} testi)');
    return true;
  }

  /// Riapre in un'altra scheda il documento com'era prima dell'OCR, senza
  /// testo OCR e senza rifare la scansione. La scheda con l'OCR resta com'è.
  void _openWithoutOcr(DocumentTab tab) {
    final original = tab.preOcrBytes;
    if (original == null) return;
    final title = tab.title;
    final isPdf = title.toLowerCase().endsWith('.pdf');
    final base = isPdf ? title.substring(0, title.length - 4) : title;
    final copy = DocumentTab.document(
      title: '$base (senza OCR)${isPdf ? title.substring(base.length) : ''}',
      bytes: Uint8List.fromList(original),
      preferences: _prefs,
    );
    copy.autoOcrChecked = true;
    _addTab(copy);
  }

  /// After the first automatic OCR, asks once whether to keep doing it for
  /// every scan or turn it off. Dismissing the dialog keeps it on; either way
  /// the question is not asked again (Settings still has the switch).
  Future<void> _offerAutoOcrChoice() async {
    unawaited(_autoOcr.markOffered());
    final keep = await showPdfDialog<bool>(
      context: context,
      builder: (context) {
        final l10n = appL10n(context);
        return AlertDialog(
          key: const ValueKey('auto-ocr-offer'),
          title: Text(l10n.ocrAutoOfferTitle),
          content: Text(l10n.ocrAutoOfferMessage),
          actions: [
            TextButton(
              key: const ValueKey('auto-ocr-offer-off'),
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.ocrAutoOfferTurnOff),
            ),
            PdfDialogSubmit.action(
                onSubmit: () => Navigator.of(context).pop(true),
                child: FilledButton(
                  key: const ValueKey('auto-ocr-offer-keep'),
                  onPressed: () => Navigator.of(context).pop(true),
                  child: Text(l10n.ocrAutoOfferKeepOn),
                )),
          ],
        );
      },
    );
    if (keep == false) {
      await _autoOcr.save(false);
      if (mounted) _toast(appL10n(context).ocrAutoTurnedOff);
    }
  }

  /// Closes the tab at [index], confirming first when it has unsaved edits.
  Future<void> _closeTab(int index) => _closeTabs([_tabs[index]]);

  /// Closes every tab in [targets] (tab objects, stable across the removals),
  /// confirming once when any of them has unsaved edits. The previously active
  /// document stays active wherever it lands; if it was closed, the selection
  /// falls to a surviving neighbour.
  Future<void> _closeTabs(List<DocumentTab> targets) async {
    if (targets.isEmpty) return;
    final dirty = targets.where((t) => t.isDirty).length;
    if (dirty > 0) {
      final ok = await _confirmDiscard(
        appL10n(context).editorUnsavedChangesCount(dirty),
      );
      if (!ok || !mounted) return;
    }
    for (final tab in targets) {
      AppLog.instance.info(
        'Chiusura documento',
        tab.isDirty
            ? 'Chiuso "${tab.title}" senza salvare le modifiche'
            : 'Chiuso "${tab.title}"',
      );
    }
    _removeTabs(targets);
  }

  /// Removes tabs after their contents have either been discarded or handed
  /// safely to another window.
  void _removeTabs(List<DocumentTab> targets) {
    _tabStripController.holdWidthAfterClose();
    setState(() => _tabSet.remove(targets));
    unawaited(_persistSession());
  }

  void _moveTabToNewWindow(DocumentTab tab) {
    final open = widget.onNewWindow;
    final session = tab.session;
    if (open == null || session == null) return;

    final handoff = DocumentHandoff.fromTab(tab);
    if (!open(context, document: handoff)) {
      _toast(appL10n(context).editorUnableToOpenNewWindow);
      return;
    }
    _removeTabs([tab]);
  }

  /// Opens the right-click context menu for the tab at [index] at [position]
  /// (global coordinates), offering Close / Close others / Close to the right /
  /// Close all. Entries that would close nothing are disabled.
  ///
  /// [onChanged] runs after the chosen action resolves; the tabs-grid overlay
  /// passes it to refresh (or dismiss itself once the last tab is gone), since
  /// the modal grid does not rebuild off the screen's own [setState].
  Future<void> _showTabMenu(
    int index,
    Offset position, {
    VoidCallback? onChanged,
  }) async {
    final tab = _tabs[index];
    final selected = await PdfEditorPresenter.of(context).menu<_TabMenuAction>(
      context,
      PdfMenuRequest<_TabMenuAction>.at(
        position,
        entries: [
          // Match the app menu's tight rows on desktop
          // (kMinInteractiveDimension stays on touch platforms).
          if (supportsOpenContainingFolder && tab.originPath != null) ...[
            PdfMenuItem(
              key: const ValueKey('tab-menu-open-folder'),
              value: _TabMenuAction.openFolder,
              label: openContainingFolderLabel,
              icon: Icons.folder_open_outlined,
              height: _appMenuItemHeight(),
            ),
            const PdfMenuDivider(),
          ],
          if (widget.onNewWindow != null && tab.session != null) ...[
            PdfMenuItem(
              key: const ValueKey('tab-menu-move-window'),
              value: _TabMenuAction.moveToNewWindow,
              label: appL10n(context).editorMoveToNewWindow,
              icon: Icons.open_in_new,
              height: _appMenuItemHeight(),
            ),
            const PdfMenuDivider(),
          ],
          PdfMenuItem(
            key: const ValueKey('tab-menu-close'),
            value: _TabMenuAction.close,
            label: appL10n(context).close,
            icon: Icons.close,
            height: _appMenuItemHeight(),
          ),
          PdfMenuItem(
            key: const ValueKey('tab-menu-close-others'),
            value: _TabMenuAction.closeOthers,
            enabled: _tabs.length > 1,
            label: appL10n(context).editorCloseOthers,
            icon: Icons.tab_unselected,
            height: _appMenuItemHeight(),
          ),
          PdfMenuItem(
            key: const ValueKey('tab-menu-close-right'),
            value: _TabMenuAction.closeRight,
            enabled: index < _tabs.length - 1,
            label: appL10n(context).editorCloseTabsToRight,
            icon: Icons.last_page,
            height: _appMenuItemHeight(),
          ),
          const PdfMenuDivider(),
          PdfMenuItem(
            key: const ValueKey('tab-menu-sort-name'),
            value: _TabMenuAction.sortByName,
            enabled: _tabs.length > 1,
            label: appL10n(context).editorSortTabsByName,
            icon: Icons.sort_by_alpha,
            height: _appMenuItemHeight(),
          ),
          PdfMenuItem(
            key: const ValueKey('tab-menu-sort-modified'),
            value: _TabMenuAction.sortByModified,
            enabled: _tabs.length > 1,
            label: appL10n(context).editorSortTabsByModified,
            icon: Icons.schedule,
            height: _appMenuItemHeight(),
          ),
          const PdfMenuDivider(),
          PdfMenuItem(
            key: const ValueKey('tab-menu-close-all'),
            value: _TabMenuAction.closeAll,
            label: appL10n(context).editorCloseAll,
            icon: Icons.close_fullscreen,
            height: _appMenuItemHeight(),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    // Re-resolve the tab's current position - nothing reorders while the modal
    // menu is up, but indexing by identity is robust regardless.
    final i = _tabs.indexOf(tab);
    if (i < 0) return;
    switch (selected) {
      case _TabMenuAction.openFolder:
        final opened = await openContainingFolder(
          tab.originPath,
          bookmark: tab.originBookmark,
        );
        if (!opened && mounted) {
          _toast(appL10n(context).editorCouldNotOpenFolder);
        }
      case _TabMenuAction.moveToNewWindow:
        _moveTabToNewWindow(tab);
      case _TabMenuAction.close:
        await _closeTabs([tab]);
      case _TabMenuAction.closeOthers:
        await _closeTabs(_tabs.where((t) => t != tab).toList());
      case _TabMenuAction.closeRight:
        await _closeTabs(_tabs.sublist(i + 1));
      case _TabMenuAction.closeAll:
        await _closeTabs(List.of(_tabs));
      case _TabMenuAction.sortByName:
        _sortTabs((a, b) => compareTabTitles(a.title, b.title));
      case _TabMenuAction.sortByModified:
        // Le piu' recenti per prime.
        _sortTabs((a, b) => b.lastModified.compareTo(a.lastModified));
    }
    onChanged?.call();
  }

  Future<bool> _confirmDiscard(String message) async {
    final result = await showPdfDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(appL10n(context).editorDiscardChangesTitle),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(appL10n(context).cancel),
          ),
          PdfDialogSubmit.action(
              onSubmit: () => Navigator.of(context).pop(true),
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(appL10n(context).editorDiscard),
              )),
        ],
      ),
    );
    return result ?? false;
  }

  // --- saving --------------------------------------------------------------

  /// Saves [tab]. A plain Save overwrites the document's on-disk origin when
  /// there is one (desktop); otherwise, and for an explicit `saveAs`, it
  /// prompts for a location (save dialog / browser download / share sheet).
  /// An in-place write that fails (e.g. permissions) falls back to save-as.
  Future<void> _save(DocumentTab tab, {bool saveAs = false}) async {
    if (!_savingTabs.add(tab)) return;
    try {
      await _saveOnce(tab, saveAs: saveAs);
    } finally {
      _savingTabs.remove(tab);
    }
  }

  Future<void> _saveOnce(DocumentTab tab, {required bool saveAs}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    FocusManager.instance.applyFocusChangesIfNeeded();
    tab.session?.finishInk();
    final session = tab.session;
    if (session == null) return;
    if (saveAs) {
      final pick = await _askPagesToSend(tab, title: 'Cosa vuoi salvare?');
      if (pick == null || !mounted) return;
      final pages = pick.pages;
      if (pages != null) {
        // Solo alcune pagine: si salva una copia e si apre in una scheda
        // nuova. Il documento davanti resta quello intero, non passa a un
        // file con poche pagine.
        await _exportPages(tab, session.exportPages(pages));
        return;
      }
    }
    // the file on disk may carry the page colour; the session never does,
    // so the next save bakes over the same base again
    final revisionLength = session.bytes.length;
    final bytes = _withBakedPageColor(session.bytes, source: session.document);
    final saveToPath = widget.saveDocumentToPath ?? saveBytesToPath;
    final inPlace = !saveAs && tab.originPath != null && supportsInPlaceSave;
    // Android: "Salva" riscrive il file gia' scelto o gia' salvato (indirizzo
    // `content://` della scheda), qualunque sia il suo nome.
    final inPlaceUri = !saveAs &&
        !inPlace &&
        tab.originUri != null &&
        supportsMobileInPlaceSave;
    // Android, documento mai salvato (nessun file scelto, nessun Salva con
    // nome fatto): il primo "Salva" chiede il nome.
    final needsName = SaveFolder.supported &&
        !inPlace &&
        !inPlaceUri &&
        _savedFolderName[tab] == null;
    var result = inPlace
        ? await saveToPath(
            bytes,
            tab.originPath!,
            bookmark: tab.originBookmark,
          )
        : inPlaceUri
            ? await saveBytesToMobileUri(bytes, tab.originUri!, name: tab.title)
            : await _saveAsDocument(context, bytes, tab.title,
                askName: saveAs || needsName, ownName: _savedFolderName[tab]);
    if (!mounted) return;
    if ((inPlace || inPlaceUri) && !result.succeeded) {
      // The origin couldn't be written (moved, read-only) - say so, then offer
      // save-as rather than stopping at the error. The edits stay in the tab
      // either way.
      AppLog.instance.error('Salvataggio documento',
          'Non riuscito sul file originale "${tab.title}": ${result.message}');
      AppDevTools.instance.addLog(
          'in-place save failed: ${tab.title} - ${result.message}',
          level: DevLogLevel.error);
      _toast(
        appL10n(context).editorSaveOriginUnavailable(pdfDisplayName(tab.title)),
        duration: const Duration(seconds: 5),
      );
      result = await _saveAsDocument(context, bytes, tab.title);
      if (!mounted) return;
    }
    if (result.succeeded) {
      AppLog.instance.ok('Salvataggio documento', 'Salvato "${tab.title}"');
      if (tab.ocrDone) {
        unawaited(_ocr.cache.markDone(bytes, session.document.pageCount));
      }
      final titleBefore = tab.title;
      final path = result.path;
      final existingBookmark =
          path != null && path == tab.originPath ? tab.originBookmark : null;
      final bookmark = path == null
          ? null
          : (await securityBookmarkForPath(path)) ?? existingBookmark;
      if (!mounted) return;
      setState(() {
        tab.markSaved(revisionLength: revisionLength);
        if (path != null) {
          tab.title = path.split(RegExp(r'[/\\]')).last;
          tab.originPath = path;
          tab.originBookmark = bookmark;
          // A stable Save As destination supersedes a private mobile/open
          // snapshot. Session restore and future Save now follow the new file.
          tab.cachePath = null;
        } else if (result.savedName != null) {
          // Android: il file e' nella cartella scelta, senza percorso. Il
          // titolo diventa il nome appena salvato: il Salva dopo aggiorna
          // quel file senza richiedere il nome, e "Salva con nome" non
          // lascia piu' il vecchio titolo che riscriverebbe l'originale.
          tab.title = result.savedName!;
          _savedFolderName[tab] = result.savedName;
          // Da ora "Salva" riscrive proprio questo file, anche se il nome
          // del documento cambia: niente piu' ritorno al nome vecchio.
          if (result.uri != null) {
            tab.originUri = result.uri;
          } else if (saveAs) {
            // Salva con nome senza un file a cui agganciarsi (iOS: foglio di
            // condivisione): la scheda non resta legata al file di prima, o il
            // Salva successivo riscriverebbe l'originale e non la copia.
            tab.originUri = null;
          }
        }
      });
      // Il file di destinazione e' cambiato (o e' il primo): si ricorda nella
      // sessione, cosi' dopo il riavvio "Salva" riscrive ancora lo stesso file.
      if (result.uri != null) unawaited(_persistSession());
      if (path == null &&
          result.savedName != null &&
          tab.title != titleBefore) {
        _autosave.noteMetadataChanged(tab);
        unawaited(_persistSession());
        unawaited(_recents.rename(
            tab.originPath ?? tab.cachePath ?? titleBefore, tab.title));
      }
      // Saving never touches the edit session, so nothing notifies the mirror -
      // tell it directly. The bytes are on the user's own disk now and the
      // recovery copy has nothing left to protect.
      // Android, file arrivato senza percorso (es. WhatsApp): la copia nella
      // cache e' ancora l'originale. Si riscrive con i byte appena salvati,
      // cosi' la sessione riapre il documento modificato. La copia di
      // recupero si cancella solo se la riscrittura riesce.
      var snapshotOk = true;
      if (path == null && result.savedName != null) {
        snapshotOk = false;
        try {
          final key = await cacheOpenedPdf(bytes);
          if (key != null && mounted && _tabs.contains(tab)) {
            tab.cachePath = key;
            _ownSnapshot.add(tab);
            _autosave.noteMetadataChanged(tab);
            unawaited(_persistSession());
            // Il file salvato compare nei recenti con il nome nuovo e la
            // copia aggiornata (con l'indirizzo del file e' sempre la stessa
            // voce, anche se la copia cambia a ogni salvataggio).
            unawaited(_recents.add(
                title: tab.title,
                cachePath: key,
                uri: tab.originUri,
                keepPosition: true));
            snapshotOk = true;
          }
        } catch (e) {
          AppDevTools.instance
              .addLog('save snapshot failed: $e', level: DevLogLevel.error);
        }
        if (!mounted) return;
      }
      if (snapshotOk) unawaited(_autosave.noteSaved(tab));
      final thumbnailEntry = _tabThumbnailEntry(tab);
      if (thumbnailEntry != null) {
        // The stored thumbnail follows the file: a restored tab and the
        // Recent files list re-render the saved revision next time.
        unawaited(_recentThumbnails.invalidate(thumbnailEntry));
      }
      if (path != null) {
        // salvare non e' aprire: la voce gia' presente non cambia posto
        _recents.add(
            title: tab.title,
            path: path,
            bookmark: tab.originBookmark,
            keepPosition: true);
        // A Save As gave the tab a reusable origin - remember it for next time.
        unawaited(_persistSession());
      }
    }
    if (result.message != null) _toast(result.message!);
  }

  /// [bytes] as they should reach a file: with the page colour painted
  /// behind every page when View options' "Save page color into file" is on,
  /// so other PDF readers show it too. A signed document is written as it
  /// is (with a toast) - repainting its pages would invalidate the
  /// signatures. [source] is the revision [bytes] came from, so an encrypted
  /// document reopens with its keys; a bake that fails for any reason saves
  /// the document unbaked rather than not at all.
  Uint8List _withBakedPageColor(Uint8List bytes, {PdfDocument? source}) {
    final color = _prefs.pageColor;
    if (!_prefs.bakePageColor || !pdfPageColorNeedsBaking(color)) return bytes;
    try {
      if (pdfPageColorBakeBlocked(source ?? PdfDocument.open(bytes))) {
        _toast(pdfL10n(context).pageColorNotBakedSigned);
        return bytes;
      }
      return pdfBakePageColor(bytes, color, source: source);
    } catch (_) {
      return bytes;
    }
  }

  /// The Save As backend: the host/test seam when one is injected, otherwise
  /// the platform's own save dialog, browser download, or share sheet.
  /// Condividi: apre il foglio di condivisione del telefono con il PDF come
  /// è adesso. Non salva nella cartella e non cambia lo stato di salvataggio.
  Future<void> _shareDocument(DocumentTab tab) async {
    tab.session?.finishInk();
    final session = tab.session;
    if (session == null) return;
    final all = _withBakedPageColor(session.bytes, source: session.document);
    final pick = await _askPagesToSend(tab);
    if (pick == null || !mounted) return;
    final pages = pick.pages;
    final bytes =
        pages == null ? all : _withBakedPageColor(session.exportPages(pages));
    final saveAs = widget.saveDocumentAs;
    final result = saveAs != null
        ? await saveAs(context, bytes, tab.title)
        : await saveBytesAs(context, bytes, tab.title,
            pdfLabel: appL10n(context).fileTypePdf);
    if (!mounted) return;
    if (result.message != null && !result.succeeded) _toast(result.message!);
  }

  /// Chiede se mandare tutto il documento, la pagina che si sta guardando o
  /// alcune pagine. Null se si annulla; `pages` null vuol dire tutto il
  /// documento. Non chiede se l'opzione e' spenta o se il documento ha una
  /// sola pagina.
  Future<PageChoice?> _askPagesToSend(DocumentTab tab,
      {String title = 'Cosa vuoi mandare?'}) async {
    final PageChoice all = (pages: null);
    final session = tab.session;
    if (!widget.askPagesBeforeSending || session == null) return all;
    final count = session.document.pageCount;
    if (count <= 1) return all;
    final current = (tab.viewer?.currentPage ?? 0).clamp(0, count - 1);
    return askPageChoice(context,
        pageCount: count, currentPage: current, title: title);
  }

  /// Chiede il nome del file prima di salvare nella cartella scelta.
  /// Null se si annulla.
  Future<String?> _askFileName(String suggested) {
    var base = safeFileName(suggested);
    if (base.toLowerCase().endsWith('.pdf')) {
      base = base.substring(0, base.length - 4);
    }
    final controller = TextEditingController(text: base);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Nome del file'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) Navigator.pop(context, name);
            },
            child: const Text('Salva'),
          ),
        ],
      ),
    );
  }

  /// I nomi con cui ogni scheda e' gia' stata scritta nella cartella di
  /// salvataggio (Android): il Salva successivo aggiorna quel file senza
  /// chiedere conferma.
  final Expando<String> _savedFolderName = Expando<String>('savedFolderName');

  /// Android: "Sostituire il file?" quando il nome scelto esiste gia'.
  Future<bool> _confirmReplaceFile(String fileName) async {
    final folder = await SaveFolder.current();
    if (!mounted) return false;
    final where = folder == null ? 'nella cartella' : 'in "${folder.name}"';
    final replace = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('replace-file-dialog'),
        title: const Text('Sostituire il file?'),
        content: Text('"$fileName" esiste già $where. '
            'Se continui, il file vecchio viene sostituito.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(appL10n(context).cancel),
          ),
          FilledButton(
            key: const ValueKey('replace-file-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Sostituisci'),
          ),
        ],
      ),
    );
    return replace == true;
  }

  /// Salva con il selettore della piattaforma. [ownName] e' il nome con cui
  /// questo documento e' gia' stato scritto nella cartella (Android): scrivere
  /// di nuovo lo stesso file e' un aggiornamento, non una sostituzione.
  Future<SaveResult> _saveAsDocument(
      BuildContext context, Uint8List bytes, String suggestedName,
      {bool askName = true, String? ownName}) async {
    final saveAs = widget.saveDocumentAs;
    if (saveAs != null) return saveAs(context, bytes, suggestedName);
    // Android: si salva nella cartella scelta dall'utente (la prima volta la
    // chiede), non piu' con il foglio di condivisione. Con askName false
    // (voce Salva) si usa il nome del documento. Se il file esiste gia' e non
    // e' quello che questo documento ha scritto, si chiede conferma.
    if (SaveFolder.supported) {
      var name = suggestedName;
      while (true) {
        if (askName) {
          final typed = await _askFileName(name);
          if (typed == null || !mounted) return SaveResult.cancelled;
          name = typed;
        }
        final fileName = SaveFolder.fileNameFor(name);
        if (fileName != ownName && await SaveFolder.exists(fileName)) {
          if (!mounted) return SaveResult.cancelled;
          if (!await _confirmReplaceFile(fileName)) {
            // con "Salva con nome" si torna a scegliere un altro nome
            if (askName && mounted) continue;
            return SaveResult.cancelled;
          }
        }
        if (!mounted) return SaveResult.cancelled;
        // ignore: use_build_context_synchronously
        return SaveFolder.save(this.context, bytes, name);
      }
    }
    return saveBytesAs(context, bytes, suggestedName,
        pdfLabel: appL10n(context).fileTypePdf);
  }

  /// Saves the pages exported out of [tab] (the thumbnail panels' Export
  /// actions) and then opens what was written in a new tab, so the pages the
  /// user just pulled out are in front of them rather than only on disk. The
  /// source document is untouched - an export reads it, it never edits it.
  ///
  /// The new tab adopts the save destination as its origin when the platform
  /// gives us one (a desktop save dialog), so Save writes straight back to the
  /// file that was just created. A browser download or a share sheet has no
  /// path to adopt, so the tab opens over the exported bytes alone and its
  /// first Save asks where they should go.
  Future<void> _exportPages(DocumentTab tab, Uint8List bytes) async {
    bytes = _withBakedPageColor(bytes);
    final result = await _saveAsDocument(context, bytes, tab.title);
    if (!mounted) return;
    if (result.succeeded) {
      final path = result.path;
      final bookmark =
          path == null ? null : await securityBookmarkForPath(path);
      if (!mounted) return;
      _openBytes(
        bytes,
        path == null
            ? ensurePdfName(tab.title)
            : path.split(RegExp(r'[/\\]')).last,
        originPath: path,
        originBookmark: bookmark,
      );
    }
    // Up to here the export said nothing at all, so a write that failed
    // (a full disk, a folder gone read-only) passed in silence.
    if (result.message != null) _toast(result.message!);
  }

  /// Shares [tabs] in one go (the tabs overview's selection): one share sheet
  /// on phones, a download each on the web, copies into a chosen folder on
  /// desktop. Each document goes out as its current revision, unsaved edits
  /// included, exactly as Save As would write it. A restored tab that was never
  /// opened is read from its file; tabs with nothing to send (still loading,
  /// failed, a comparison) or whose file can no longer be read are left out,
  /// with a toast saying how many.
  Future<void> _shareTabs(List<DocumentTab> tabs) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final documents = <SharedDocument>[];
    var skipped = 0;
    for (final tab in tabs) {
      final bytes = await _shareableBytes(tab);
      if (!mounted) return;
      if (bytes == null) {
        skipped++;
      } else {
        documents.add((bytes: bytes, name: tab.title));
      }
    }
    if (skipped > 0) _toast(appL10n(context).editorTabsNotShared(skipped));
    if (documents.isEmpty) return;
    final share = widget.shareDocuments ?? shareDocumentsAs;
    final result = await share(context, documents);
    if (mounted && result.message != null) _toast(result.message!);
  }

  /// Manda il documento (con le modifiche attuali) su WhatsApp: a un contatto
  /// salvato ([chooseSaved]) oppure scegliendo il contatto dentro WhatsApp.
  Future<void> _showOpenWithRank() async {
    final problem = await OpenWithRank.show();
    if (problem != null && mounted) _toast(problem);
  }

  Future<void> _sendWhatsapp(DocumentTab tab,
      {required bool chooseSaved}) async {
    if (!WhatsappSend.supported) {
      AppLog.instance.error('Invio WhatsApp',
          'Non disponibile su questo sistema (${defaultTargetPlatform.name})');
      _toast(WhatsappSend.unsupportedMessage);
      return;
    }
    try {
      FocusManager.instance.primaryFocus?.unfocus();
      final all = await _shareableBytes(tab);
      if (!mounted) return;
      if (all == null) {
        _toast('Documento non disponibile');
        return;
      }
      final pick = await _askPagesToSend(tab);
      if (pick == null || !mounted) return;
      final pages = pick.pages;
      final session = tab.session;
      final bytes = pages != null && session != null
          ? _withBakedPageColor(session.exportPages(pages))
          : all;
      String? number;
      if (chooseSaved) {
        final contact = await WhatsappSend.pickContact(context);
        if (contact == null || !mounted) return;
        number = contact.number;
      }
      final r = await WhatsappSend.send(
          bytes: bytes,
          name: tab.title.isEmpty ? 'documento.pdf' : tab.title,
          number: number);
      if (r == 'no_whatsapp' && mounted) _toast('WhatsApp non installato');
    } catch (e) {
      if (mounted) _toast('WhatsApp: $e');
    }
  }

  /// The bytes [tab] would save, or null when it has none to give.
  Future<Uint8List?> _shareableBytes(DocumentTab tab) async {
    tab.session?.finishInk();
    final session = tab.session;
    if (session != null) {
      return _withBakedPageColor(session.bytes, source: session.document);
    }
    final deferred = tab.deferredBytes;
    if (deferred != null) return _withBakedPageColor(deferred);
    final path = tab.originPath;
    if (!tab.isDeferredPath || path == null) return null;
    try {
      return _withBakedPageColor(
          await _readOriginFully(path: path, bookmark: tab.originBookmark));
    } catch (_) {
      return null;
    }
  }

  /// Mobile picks are app-managed copies; their title is the share filename.
  /// Keep the live edit session and its saved baseline while renaming the copy.
  Future<void> _renameDocument(DocumentTab tab) async {
    if (!_usesMobileShare || tab.session == null) return;
    final name = await showRenameDocumentDialog(context, tab.title);
    if (!mounted || !_tabs.contains(tab) || name == null || name == tab.title) {
      return;
    }
    final oldTitle = tab.title;
    setState(() => tab.title = name);
    _autosave.noteMetadataChanged(tab);
    unawaited(_persistSession());
    // Update existing metadata immediately. A pending initial snapshot reads
    // tab.title when it records its Recent entry, so it also gets the new name.
    unawaited(_recents.rename(
        tab.originPath ?? tab.cachePath ?? oldTitle, tab.title));
    if (tab.originPath == null && tab.cachePath == null && canCacheRecentPdfs) {
      // New scans have no source snapshot yet. Give the renamed copy a
      // reusable source for Recent files and session restoration too.
      await _snapshotOpenedDocument(tab, tab.session!.bytes);
      if (mounted && _tabs.contains(tab)) _autosave.noteMetadataChanged(tab);
    }
  }

  // --- printing ------------------------------------------------------------

  Future<void> _reduceFileSize(
    DocumentTab tab, {
    bool initialConvertScannedLineArt = false,
  }) async {
    final session = tab.session;
    if (session == null) return;
    final l10n = appL10n(context);
    if (session.document.cos.isEncrypted) {
      _toast(l10n.reduceSizeEncrypted);
      return;
    }
    if (session.document.cos.populatedRanges != null) {
      _toast(l10n.reduceSizeIncomplete);
      return;
    }
    // A copy must include what is on the page now, including ink that is
    // waiting for its auto-commit timer and the inline editor's current text.
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(Duration.zero);
    if (!mounted || !identical(tab.session, session)) return;
    session.finishInk();
    final bytes = Uint8List.fromList(session.bytes);
    await showReduceFileSizeDialog(
      context,
      bytes: bytes,
      title: tab.title,
      hasSignatures: PdfSignature.of(session.document).isNotEmpty,
      runner: widget.compressDocument,
      saveCopy: _saveAsDocument,
      initialConvertScannedLineArt: initialConvertScannedLineArt,
      openCopy: (reduced, name) {
        if (!mounted) return;
        _readOnly = false;
        _addTab(
            DocumentTab.document(
              title: name,
              bytes: reduced,
              preferences: _prefs,
            ),
            createdKind: 'Ridotto');
      },
    );
  }

  /// Reuses a keyless (Sigstore/Fulcio) identity across signatures while its
  /// short-lived certificate (~10 min) stays valid, so most boxes need no
  /// fresh OIDC sign-in.
  final _keylessCache = KeylessIdentityCache();

  /// A keyless identity for signing: the cached one while its cert is valid,
  /// else freshly minted via [tokenProvider] (interactive or silent).
  Future<PdfSigningIdentity?> _obtainKeyless(
          BuildContext context, OidcTokenProvider tokenProvider) =>
      _keylessCache.obtain(
          context,
          (context) =>
              keylessSigningIdentity(context, tokenProvider: tokenProvider));

  /// Opens the digital-signature dialog and signs. When [placement] is set
  /// (the signature-box tool drew a rectangle), the dialog offers the visible
  /// appearance (hand-drawn mark, logo backdrop) and the signature is rendered
  /// into that box; otherwise the signature is invisible.
  Future<void> _digitallySign(DocumentTab tab,
      {SignaturePlacement? placement}) async {
    final session = tab.session;
    if (session == null || _digitallySigning) return;
    setState(() => _digitallySigning = true);
    try {
      final tokenProvider = widget.oidcTokenProvider;
      final silentProvider = widget.oidcSilentTokenProvider;
      final options = await (widget.digitalSignatureOptionsProvider ??
          (context) => showDigitalSigningDialog(
                context,
                createKeylessIdentity: tokenProvider == null
                    ? null
                    : (context) => _obtainKeyless(context, tokenProvider),
                timestampClient:
                    tokenProvider == null ? null : defaultTimestampClient,
                // On the web the OAuth broker can't complete in a browser tab,
                // so keyless is native-only; tell the user where to find it.
                keylessUnavailable: kIsWeb,
                // Pre-select keyless on open only via the silent provider, so
                // opening the dialog never launches the browser. It reuses the
                // cached Fulcio identity while its cert is valid (~10 min), so
                // most boxes need no OIDC token at all.
                autoCreateKeylessIdentity:
                    (tokenProvider == null || silentProvider == null)
                        ? null
                        : (context) => _obtainKeyless(context, silentProvider),
                placement: placement,
                logoPicker: placement == null ? null : pickImageBytesFromSource,
                pageCount: session.document.pageCount,
              ))(context);
      if (!mounted || options == null || !_tabs.contains(tab)) return;
      final keyless = options.keylessIdentity;
      final selfSigned = options.selfSignedIdentity;
      if (keyless != null) {
        await session.addKeylessSignature(
          keyless,
          timestampClient: options.timestampClient!,
          fieldName: options.fieldName,
          reason: options.reason,
          location: options.location,
          contactInfo: options.contactInfo,
          signingTime: options.signingTime,
          appearance: options.appearance,
        );
      } else if (selfSigned != null) {
        await session.addSelfSignedSignature(
          selfSigned,
          fieldName: options.fieldName,
          reason: options.reason,
          location: options.location,
          contactInfo: options.contactInfo,
          signingTime: options.signingTime,
          appearance: options.appearance,
        );
      } else {
        await session.addDigitalSignature(
          options.identity!,
          fieldName: options.fieldName,
          reason: options.reason,
          location: options.location,
          contactInfo: options.contactInfo,
          signingTime: options.signingTime,
          appearance: options.appearance,
        );
      }
      if (!mounted || !_tabs.contains(tab)) return;
      // Signing is a document revision, then follows the normal save path so
      // an existing origin is overwritten and an untitled document gets a
      // Save As destination. Cancelling Save As leaves the signed tab dirty.
      await _save(tab);
      // Offer an immediate undo, in case the signature was placed by accident.
      if (mounted && _tabs.contains(tab)) _offerSignatureUndo(tab);
    } on FormatException catch (error) {
      if (mounted) {
        _toast(appL10n(context).editorCouldNotSign(error.message));
      }
    } catch (error) {
      if (mounted) _toast(appL10n(context).editorCouldNotSign('$error'));
    } finally {
      if (mounted) setState(() => _digitallySigning = false);
    }
  }

  /// Shows a snackbar offering to undo a signature just placed (its revision
  /// sits on the undo stack), removing it and re-saving without it.
  void _offerSignatureUndo(DocumentTab tab) {
    final session = tab.session;
    if (session == null || !session.canUndo) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(appL10n(context).editorDocumentSigned),
        behavior: SnackBarBehavior.floating,
        margin: pdfFloatingToastMargin(context),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: appL10n(context).undo,
          onPressed: () => unawaited(_undoSignature(tab)),
        ),
      ));
  }

  /// Removes the just-placed signature (undoes its revision) and re-saves so
  /// the file no longer carries it.
  Future<void> _undoSignature(DocumentTab tab) async {
    final session = tab.session;
    if (session == null || !session.canUndo || !_tabs.contains(tab)) return;
    session.undo();
    if (!mounted || !_tabs.contains(tab)) return;
    await _save(tab);
    if (mounted) _toast(appL10n(context).editorSignatureRemoved);
  }

  /// Prints the current revision through dart_pdf_printing: directly to the
  /// chosen Windows queue, or through the native/browser print dialog on
  /// other platforms. Unsaved edits are included.
  /// A failed or unavailable backend surfaces as a toast rather than throwing.
  ///
  /// The app previews and prepares the chosen physical sheets on every
  /// platform, so page ranges, scaling, markup choices and sheet layout also
  /// work with backends that accept only a complete PDF.
  Future<void> _print(DocumentTab tab, {bool pacedOnly = false}) async {
    final session = tab.session;
    if (session == null) return;
    try {
      // "Stampa a fogli…": gia' pronta per un foglio alla volta, senza
      // toccare le impostazioni. Se l'indirizzo della stampante non c'e' o non
      // va, lo si chiede ora, una volta sola.
      PacedPrintSettings? pacedSetup;
      if (pacedOnly && !PacedPrintSettings.platformSupported) {
        // La voce c'e' su ogni sistema; dove non si puo' dice perche'.
        _toast('La stampa a fogli funziona solo su Android e iPhone');
        return;
      }
      if (pacedOnly) {
        pacedSetup = await _ensurePacedSettings();
        if (pacedSetup == null || !mounted) return;
      }
      // Finish visible drafts before the preview detaches its print source.
      // Keyboard shortcuts can arrive while inline text still owns focus,
      // and recently lifted ink strokes may still await their commit timer.
      FocusManager.instance.primaryFocus?.unfocus();
      FocusManager.instance.applyFocusChangesIfNeeded();
      session.finishInk();
      // "Stampa…" va alla finestra di stampa del sistema. Solo "Stampa a
      // fogli…" stampa dal telefono: li' l'anteprima cerca le stampanti.
      final network = pacedSetup != null && widget.printDocument == null;
      if (!mounted) return;
      final job = await showPrintPreviewDialog(
        context,
        document: session.document,
        title: tab.title,
        currentPage: tab.viewer?.currentPage ?? 0,
        selectedPages: session.selectedPages,
        addFiles: _pickPrintFiles,
        pdfLabel: 'Salva PDF',
        deferLabel: 'Differita',
        savedNetworkPrinter: pacedSetup?.name,
        pauseSeconds: pacedSetup?.pauseSeconds,
        pauseChoices: PacedPrintSettings.pauseChoices,
        findNetworkPrinters: !network
            ? null
            : () async => [
                  for (final p in await discoverIppPrinters())
                    PrintNetworkPrinter(name: p.name, address: p.address),
                ],
      );
      if (job == null || !mounted || !_tabs.contains(tab)) return;
      if (job.action == PrintPreviewAction.pdf) {
        await _printToPdf(tab, job);
        return;
      }
      if (job.action == PrintPreviewAction.deferred) {
        await _deferPrint(tab, job);
        return;
      }
      final bytes = preparePrintDocument(job.document, job.settings,
          twoSided: job.destination != null &&
              job.destination!.duplex != PrintDuplex.simplex);
      final injected = widget.printDocument;
      final chosen = job.networkPrinter;
      final duplex = job.destination?.duplex ?? PrintDuplex.simplex;
      final sides = ippSides(
          twoSided: duplex != PrintDuplex.simplex,
          shortEdge: duplex == PrintDuplex.shortEdge);
      if (pacedSetup != null) {
        final paced = pacedSetup.copyWith(
            enabled: true,
            host: chosen?.address,
            name: chosen?.name,
            pauseSeconds: job.pauseSeconds);
        await paced.save();
        if (!mounted) return;
        // Un foglio alla volta, con pausa: parte da solo e va avanti anche
        // fuori da questa pagina e, su Android, con l'app in secondo piano.
        if (PacedPrint.instance.running) {
          _toast('C\'e\' gia\' una stampa a fogli in corso');
          return;
        }
        unawaited(PacedPrint.instance.start(
          sheets: await _asSeenOnScreen(bytes),
          title: tab.title,
          settings: paced,
          sides: sides,
          notifier: const AndroidPacedPrintNotifier(),
        ));
        _watchPacedPrint();
        _toast('Stampa a fogli avviata: un foglio ogni ${paced.pauseSeconds} '
            'secondi. Puoi lasciare l\'app.');
      } else if (injected != null) {
        await injected(bytes: bytes, title: tab.title);
      } else {
        await printPdfWithProgress(context,
            bytes: await _asSeenOnScreen(bytes),
            title: tab.title,
            useDocumentPageSize: true,
            destination: job.destination);
      }
    } catch (error, stack) {
      // The toast stays generic; the log keeps the cause (a composer error,
      // or the native runner's "... (Windows error N)" message).
      AppDevTools.instance.addLog(
          'print failed: ${tab.title} - ${_describePrintError(error)}\n$stack',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotPrint(tab.title));
    }
  }

  /// Le impostazioni della stampa a fogli pronte all'uso: se manca l'indirizzo
  /// della stampante (o non e' valido) lo chiede e lo salva. Null se si annulla.
  Future<PacedPrintSettings?> _ensurePacedSettings() async {
    final saved = await PacedPrintSettings.load();
    final resolution = await resolvePacedPrinter(
      saved,
      onSearching: () {
        if (mounted) _toast('Cerco la stampante in rete…');
      },
      choose: (found) async =>
          mounted ? showPrinterChoiceDialog(context, found) : null,
    );
    if (!mounted) return null;
    var result = resolution.settings;
    if (result == null) {
      if (!resolution.noneFound) return null; // ha annullato la scelta
      // Nessuna stampante trovata da sola: ultima possibilita', a mano.
      result = await showPacedPrintSetupDialog(
        context,
        saved.copyWith(enabled: true),
        note: 'Non trovo la stampante in rete. Controlla che telefono e '
            'stampante siano sulla stessa Wi-Fi, oppure scrivi l\'indirizzo.',
      );
      if (result == null) return null;
    }
    await result.save();
    return result;
  }

  /// Dice com'e' finita la stampa a fogli se l'app e' ancora aperta: finita,
  /// fermata o interrotta (con il motivo).
  void _watchPacedPrint() {
    final status = PacedPrint.instance.status;
    void listener() {
      final s = status.value;
      if (s.running || s.phase == PacedPrintPhase.idle) return;
      status.removeListener(listener);
      if (mounted) _toast(s.text);
    }

    status.addListener(listener);
  }

  /// "Salva PDF" dalla finestra di stampa: i fogli composti (pagine scelte,
  /// orientamento, pagine per foglio) in un PDF, senza passare dalla stampante.
  Future<void> _printToPdf(DocumentTab tab, PrintPreviewResult job) async {
    try {
      final bytes = preparePrintDocument(job.document, job.settings);
      final result = await _saveAsDocument(context, bytes, tab.title);
      if (!mounted) return;
      if (result.message != null && !result.succeeded) _toast(result.message!);
    } catch (error, stack) {
      AppLog.instance.error('Stampa su PDF', '$error', stack);
      if (mounted) _toast('PDF non salvato: ${openErrorSummary(error)}');
    }
  }

  static String _deferredOrientation(PrintOrientation o) => switch (o) {
        PrintOrientation.portrait => 'Verticale',
        PrintOrientation.landscape => 'Orizzontale',
        PrintOrientation.auto => 'Orientamento automatico',
      };

  static String _deferredPaper(PrintPaperSize p) => switch (p) {
        PrintPaperSize.auto => '',
        PrintPaperSize.letter => 'Letter',
        PrintPaperSize.legal => 'Legal',
        PrintPaperSize.tabloid => 'Tabloid',
        _ => p.name.toUpperCase(),
      };

  /// Chiede come stampare il gruppo (fronte/retro o solo fronte) e il nome.
  /// Null se si annulla.
  Future<({String name, bool twoSided})?> _askDeferredOptions(String title) {
    var base = title.trim();
    if (base.toLowerCase().endsWith('.pdf')) {
      base = base.substring(0, base.length - 4).trim();
    }
    final controller = TextEditingController(text: base);
    var twoSided = false;
    return showDialog<({String name, bool twoSided})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          void confirm() => Navigator.of(context)
              .pop((name: controller.text.trim(), twoSided: twoSided));
          return AlertDialog(
            key: const ValueKey('deferred-print-options'),
            title: const Text('Stampa differita'),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('deferred-print-name'),
                    controller: controller,
                    decoration: const InputDecoration(labelText: 'Nome'),
                    onSubmitted: (_) => confirm(),
                  ),
                  const SizedBox(height: 16),
                  SegmentedButton<bool>(
                    key: const ValueKey('deferred-print-sides'),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: false, label: Text('Solo fronte')),
                      ButtonSegment(value: true, label: Text('Fronte/retro')),
                    ],
                    selected: {twoSided},
                    onSelectionChanged: (s) =>
                        setState(() => twoSided = s.first),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(appL10n(context).cancel),
              ),
              FilledButton(
                key: const ValueKey('deferred-print-add'),
                onPressed: confirm,
                child: const Text('Metti in coda'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// "Differita" dalla finestra di stampa: i fogli composti restano nella
  /// coda della stampa differita finche' non li stampi.
  Future<void> _deferPrint(DocumentTab tab, PrintPreviewResult job) async {
    final options = await _askDeferredOptions(tab.title);
    if (options == null || !mounted) return;
    try {
      final bytes = preparePrintDocument(job.document, job.settings,
          twoSided: options.twoSided);
      final sheets = PdfDocument.open(bytes).pageCount;
      var name = options.name;
      if (name.isEmpty) name = tab.title;
      final item = DeferredPrintItem(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        name: name,
        summary: deferredSummary(
          twoSided: options.twoSided,
          orientation: _deferredOrientation(job.settings.orientation),
          paper: _deferredPaper(job.settings.paperSize),
        ),
        pages: job.settings.pages.length,
        sheets: sheets,
        createdAt: DateTime.now(),
        twoSided: options.twoSided,
      );
      await openDeferredPrintStore().add(item, bytes);
      AppLog.instance.ok('Stampa differita', 'In coda: ${item.name}');
      if (mounted) _toast('Messo in coda: ${item.name}');
    } catch (error, stack) {
      AppLog.instance.error('Stampa differita', '$error', stack);
      if (mounted) {
        _toast('Non messo in coda: ${openErrorSummary(error)}');
      }
    }
  }

  /// Apre la coda della stampa differita.
  Future<void> _openDeferredPrint() {
    return showDeferredPrint(
      context,
      store: openDeferredPrintStore(),
      print: _printDeferredItem,
      savePdf: (item, bytes) async {
        final result = await _saveAsDocument(context, bytes, item.name);
        if (!mounted) return;
        if (result.message != null && !result.succeeded) {
          _toast(result.message!);
        }
      },
    );
  }

  /// Stampa un gruppo della coda: true se e' andato al sistema di stampa.
  Future<bool> _printDeferredItem(
      DeferredPrintItem item, Uint8List bytes) async {
    try {
      final result = await printPdfWithProgress(context,
          bytes: await _asSeenOnScreen(bytes),
          title: item.name,
          useDocumentPageSize: true);
      // l'esito resta nel Log: se un gruppo non esce dalla coda si vede perche'
      AppLog.instance.info(
          'Stampa differita',
          '${item.name}: esito ${result.name}'
              '${result == PrintDialogResult.handedToSystem ? ', tolto dalla coda' : ', resta in coda'}');
      return result == PrintDialogResult.handedToSystem;
    } catch (error, stack) {
      AppLog.instance.error('Stampa differita', '$error', stack);
      if (mounted) _toast('Stampa non riuscita: ${item.name}');
      return false;
    }
  }

  /// I fogli da stampare come li vede l'utente: ogni foglio diventa
  /// un'immagine disegnata dallo stesso motore dello schermo (300 dpi).
  /// Il modulo usa caratteri non incorporati (Times New Roman): la stampante
  /// li sostituisce con un suo font e le righe fatte di \"_____\" cadono in
  /// un punto un po' diverso da quello dello schermo, cosi' la scritta
  /// finisce a cavallo della riga. Stampando l'immagine, quello che si vede
  /// a video e' quello che esce. Se la trasformazione non riesce si stampa
  /// il PDF com'e'. Solo Android e iOS.
  Future<Uint8List> _asSeenOnScreen(Uint8List sheets) async {
    // solo telefoni e tablet: li' la stampa passa dal renderer del sistema;
    // il desktop ha il suo percorso (pagine vettoriali verso la coda)
    final mobile = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (!mobile) return sheets;
    try {
      final raster = await rasterizePdfForPrinting(
        PdfDocument.open(sheets),
        dpi: 300,
        jpegQuality: 92,
      );
      AppLog.instance.ok('Stampa', 'Fogli stampati come a schermo (300 dpi)');
      return raster;
    } catch (error, stack) {
      AppLog.instance.error('Stampa', 'Immagine non riuscita: $error', stack);
      return sheets;
    }
  }

  static String _describePrintError(Object error) => switch (error) {
        PlatformException(:final code, :final message, :final details) =>
          'PlatformException($code): $message'
              '${details == null ? '' : ' [$details]'}',
        _ => '$error',
      };

  /// Adds files to this print job without opening tabs or editing the source.
  Future<List<PdfDocument>> _pickPrintFiles() async {
    final files = await pickPdfFiles(appL10n(context).fileTypePdf);
    final documents = <PdfDocument>[];
    for (final file in files) {
      final document = PdfDocument.open(await file.readAsBytes());
      // Opening is lazy: reject malformed page trees here, before the dialog
      // merges anything into its temporary batch.
      if (document.pageCount == 0) {
        throw StateError('The selected PDF has no printable pages.');
      }
      documents.add(document);
    }
    return documents;
  }

  /// Prints the active document, if one is open - bound to ⌘P / Ctrl+P.
  void _printActive() {
    final tab = _active;
    if (tab?.session != null) unawaited(_print(tab!));
  }

  // --- image export --------------------------------------------------------

  /// Renders the page the viewer is currently on to a PNG/JPEG and saves it
  /// (save dialog on desktop, download on web, share sheet on mobile). The
  /// current revision is used, so unsaved edits are included. Prompts for the
  /// format and resolution first.
  Future<void> _exportImage(DocumentTab tab) async {
    final session = tab.session;
    final viewer = tab.viewer;
    if (session == null || viewer == null) return;

    final options = await showImageExportDialog(context);
    if (options == null || !mounted) return;

    final pageIndex =
        viewer.currentPage.clamp(0, session.document.pageCount - 1);
    try {
      final bytes = await PdfPageExport.exportPage(
        session.document.page(pageIndex),
        format: options.format.rasterFormat,
        dpi: options.dpi,
        // the image carries the page colour when saved PDFs do
        pageColor:
            _prefs.bakePageColor ? _prefs.pageColor : const Color(0xFFFFFFFF),
      );
      if (!mounted) return;
      final name =
          imageExportFileName(tab.title, pageIndex + 1, options.format);
      final result = await saveImageBytesAs(
          context, bytes, name, options.format.mimeType,
          imageLabel: appL10n(context).fileTypeImages);
      if (result.message != null) _toast(result.message!);
    } catch (_) {
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  // --- plain text export ---------------------------------------------------

  /// Salva il testo di tutto il documento in un file `.txt`, con una riga vuota
  /// tra le pagine. Si legge la versione attuale, modifiche non salvate
  /// comprese. Se nel PDF non c'è testo (una scansione, cioè solo immagini)
  /// propone prima l'OCR.
  Future<void> _exportText(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      _toast('Leggo il testo…', duration: const Duration(seconds: 4));
      final result = await pdfToPlainText(session.document);
      if (!mounted) return;
      if (!plainTextHasContent(result.text)) {
        await _offerOcrBeforeText();
        return;
      }
      final saved = await saveTextAs(
          context, result.text, textExportFileName(tab.title),
          typeLabel: 'Testo semplice');
      if (!mounted) return;
      final unread = result.failedPages.isEmpty
          ? ''
          : 'Pagine non lette: ${result.failedPages.map((i) => i + 1).join(', ')}.';
      final message = [if (saved.message != null) saved.message!, unread]
          .where((m) => m.isNotEmpty)
          .join('\n');
      if (message.isNotEmpty) _toast(message);
    } catch (e) {
      AppDevTools.instance.addLog('text export failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Salva il documento come file Word (`.docx`): i paragrafi si ricostruiscono
  /// dalle righe di testo. Prima versione: l'impaginazione non è identica,
  /// le tabelle diventano testo e le immagini non vengono portate. Se nel PDF
  /// non c'è testo (una scansione) propone prima l'OCR.
  Future<void> _exportWord(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      _toast('Preparo il file Word…', duration: const Duration(seconds: 4));
      final result = await pdfToDocx(session.document);
      if (!mounted) return;
      if (result.paragraphs == 0) {
        await _offerOcrBeforeText();
        return;
      }
      final saved = await saveDocxAs(
          context, result.bytes, docxExportFileName(tab.title),
          typeLabel: 'Documento Word');
      if (!mounted) return;
      final unread = result.failedPages.isEmpty
          ? ''
          : 'Pagine non lette: ${result.failedPages.map((i) => i + 1).join(', ')}.';
      final message = [if (saved.message != null) saved.message!, unread]
          .where((m) => m.isNotEmpty)
          .join('\n');
      if (message.isNotEmpty) _toast(message);
    } catch (e) {
      AppDevTools.instance.addLog('word export failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Converte il documento in Word (`.docx`, stesso motore di "Esporta come
  /// Word") e lo apre subito con l'app scelta da Android, senza passare dal
  /// foglio di condivisione. Il file resta nella cartella temporanea.
  Future<void> _openInWord(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      _toast('Preparo il file Word…', duration: const Duration(seconds: 4));
      final result = await pdfToDocx(session.document);
      if (!mounted) return;
      if (result.paragraphs == 0) {
        await _offerOcrBeforeText();
        return;
      }
      final problem = await OpenFileExternal.view(
        result.bytes,
        name: docxExportFileName(tab.title),
        mimeType:
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        appName: 'Word',
      );
      if (!mounted) return;
      if (problem != null) _toast(problem);
    } catch (e) {
      AppDevTools.instance.addLog('open in word failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Converte il documento in Excel (`.xlsx`, stesso motore di "Esporta come
  /// Excel", documento intero) e lo apre subito con l'app scelta da Android,
  /// senza passare dal foglio di condivisione. Il file resta nella cartella
  /// temporanea.
  Future<void> _openInExcel(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      _toast('Preparo il file Excel…', duration: const Duration(seconds: 4));
      final result = await pdfToXlsx(session.document);
      if (!mounted) return;
      if (result.cells == 0) {
        await _offerOcrBeforeText();
        return;
      }
      final problem = await OpenFileExternal.view(
        result.bytes,
        name: xlsxExportFileName(tab.title),
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        appName: 'Excel',
      );
      if (!mounted) return;
      if (problem != null) _toast(problem);
    } catch (e) {
      AppDevTools.instance.addLog('open in excel failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Salva il documento come file Excel (`.xlsx`), una scheda per ogni pagina
  /// con del testo: righe dalla posizione verticale del testo, colonne dagli
  /// spazi larghi, numeri veri nelle celle. Prima versione, documento intero.
  /// Se nel PDF non c'è testo (una scansione) propone prima l'OCR.
  Future<void> _exportExcel(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      _toast('Preparo il file Excel…', duration: const Duration(seconds: 4));
      final result = await pdfToXlsx(session.document);
      if (!mounted) return;
      if (result.cells == 0) {
        await _offerOcrBeforeText();
        return;
      }
      final saved = await saveXlsxAs(
          context, result.bytes, xlsxExportFileName(tab.title),
          typeLabel: 'Foglio Excel');
      if (!mounted) return;
      final unread = result.failedPages.isEmpty
          ? ''
          : 'Pagine non lette: ${result.failedPages.map((i) => i + 1).join(', ')}.';
      final message = [if (saved.message != null) saved.message!, unread]
          .where((m) => m.isNotEmpty)
          .join('\n');
      if (message.isNotEmpty) _toast(message);
    } catch (e) {
      AppDevTools.instance.addLog('excel export failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Salva il documento come file CSV (`.csv`): le righe e le colonne del file
  /// Excel, una dopo l'altra, campi separati da punto e virgola. Se nel PDF non
  /// c'è testo (una scansione) propone prima l'OCR.
  Future<void> _exportCsv(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      _toast('Preparo il file CSV…', duration: const Duration(seconds: 4));
      final result = await pdfToCsv(session.document);
      if (!mounted) return;
      if (result.cells == 0) {
        await _offerOcrBeforeText();
        return;
      }
      final saved = await saveCsvAs(
          context, result.text, csvExportFileName(tab.title),
          typeLabel: 'File CSV');
      if (!mounted) return;
      final unread = result.failedPages.isEmpty
          ? ''
          : 'Pagine non lette: ${result.failedPages.map((i) => i + 1).join(', ')}.';
      final message = [if (saved.message != null) saved.message!, unread]
          .where((m) => m.isNotEmpty)
          .join('\n');
      if (message.isNotEmpty) _toast(message);
    } catch (e) {
      AppDevTools.instance.addLog('csv export failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Salva come file Excel (`.xlsx`) solo una zona di una pagina: si sceglie
  /// la pagina e si disegna il rettangolo (o si prende la pagina intera), e
  /// righe e colonne si cercano solo lì dentro. Molto più preciso del
  /// documento intero su una tabella in mezzo ad altro testo.
  Future<void> _exportExcelZone(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      session.finishInk();
      final bytes = Uint8List.fromList(session.bytes);
      final document = session.document.openAppended(bytes);
      final zone = await pickPageZone(
        context,
        name: tab.title,
        bytes: bytes,
        document: document,
        initialPage: tab.viewer?.currentPage ?? 0,
      );
      if (zone == null || !mounted) return;
      final result = pdfZoneToXlsx(document, zone.page, zone.region);
      if (result.cells == 0) {
        _toast('Nella zona scelta non c\'è testo. Se è una scansione, fai '
            'prima l\'OCR.');
        return;
      }
      final saved = await saveXlsxAs(
          context, result.bytes, xlsxZoneFileName(tab.title, zone.page),
          typeLabel: 'Foglio Excel');
      if (!mounted) return;
      if (saved.message != null) _toast(saved.message!);
    } catch (e) {
      AppDevTools.instance.addLog('excel zone export failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(appL10n(context).editorCouldNotExport(tab.title));
    }
  }

  /// Toglie (o allarga) una striscia vuota di una pagina, verticale o
  /// orizzontale (tasto Gira): si disegna il rettangolo sulla parte vuota, con
  /// un cursore si sceglie quanto spazio lasciare, e le due parti (sinistra e
  /// destra, oppure sopra e sotto) si avvicinano. Il
  /// risultato e' una pagina nuova, piu' stretta, che prende il posto di
  /// quella scelta in una copia del documento, aperta in una scheda nuova e
  /// salvata come file. Il taglio e' una sola modifica: con le frecce Annulla
  /// e Ripeti si toglie e si rimette. Il documento di partenza non cambia.
  Future<void> _removePageStrip(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      session.finishInk();
      final bytes = Uint8List.fromList(session.bytes);
      final document = session.document.openAppended(bytes);
      final choice = await pickPageStrip(
        context,
        name: tab.title,
        bytes: bytes,
        document: document,
        initialPage: tab.viewer?.currentPage ?? 0,
      );
      if (choice == null || !mounted) return;
      final result = removePageStrip(
        source: document,
        page: choice.page,
        strip: choice.strip,
        gap: choice.gap,
        horizontal: choice.horizontal,
        lineOnly: choice.lineOnly,
      );
      if (!mounted) return;
      _readOnly = false;
      // La scheda nuova parte come copia dell'originale e il taglio e' una
      // modifica sua: cosi' Annulla riporta la pagina com'era e Ripeti la
      // rifa'.
      final copy = DocumentTab.document(
        title: stripTabTitle(tab.title, choice.page),
        bytes: bytes,
        preferences: _prefs,
        initiallyDirty: true,
      );
      final copySession = copy.session;
      if (copySession == null) {
        throw StateError('scheda della copia senza sessione');
      }
      final adjusted = PdfDocument.open(result);
      copySession.apply((editor) {
        editor.appendPagesFrom(adjusted, at: choice.page + 1, outlines: false);
        editor.removePage(choice.page);
      });
      _addTab(copy);
      _toast(
          'Pagina ${choice.page + 1} sistemata. Annulla e Ripeti sono attivi.');
      // Il file nuovo si salva subito, cosi' compare nei recenti accanto
      // all'originale.
      await _save(copy);
    } on FormatException catch (e) {
      if (mounted) _toast('Spazio non tolto: ${e.message}.');
    } catch (e) {
      AppDevTools.instance.addLog('strip remove failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast('Spazio non tolto: ${openErrorSummary(e)}');
    }
  }

  /// Scrive il numero su ogni pagina (o dalla pagina scelta in poi), come una
  /// sola modifica che si può annullare.
  Future<void> _numberPages(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      final options = await showPageNumbersDialog(context,
          pageCount: session.document.pageCount);
      if (options == null || !mounted) return;
      session.finishInk();
      final changed = session.apply((e) => applyPageNumbers(e, options));
      _toast(changed
          ? 'Numeri di pagina aggiunti.'
          : 'Nessuna pagina da numerare.');
    } catch (e) {
      AppDevTools.instance.addLog('page numbers failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted)
        _toast('Numeri di pagina non aggiunti: ${openErrorSummary(e)}');
    }
  }

  /// Le pagine (da 0) dove la ricerca attuale ha trovato qualcosa.
  Set<int> _searchHitPages(DocumentTab? tab) => {
        for (final result in tab?.viewer?.searchResults ??
            const <PdfSearchResult>[])
          result.pageIndex,
      };

  /// Apre in una scheda nuova una copia del PDF senza password. Il documento e'
  /// gia' aperto con la sua password; la copia e' in chiaro, quindi si puo'
  /// condividere e salvare da li' senza password. L'originale non cambia.
  Future<void> _removePassword(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      session.finishInk();
      if (!session.document.cos.isEncrypted) {
        _toast('Il PDF non ha una password.');
        return;
      }
      final plain = session.document.decryptedCopy();
      _readOnly = false;
      _addTab(DocumentTab.document(
        title: decryptedTabTitle(tab.title),
        bytes: plain,
        preferences: _prefs,
        initiallyDirty: true,
      ));
      _toast('Copia senza password aperta in una scheda nuova: '
          'da lì puoi condividerla o salvarla.');
    } catch (e) {
      AppDevTools.instance.addLog('remove password failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast('Password non tolta: ${openErrorSummary(e)}');
    }
  }

  /// Rende compilabile il documento: cerca le righe su cui scrivere e le
  /// caselline, e ci mette sopra campi di modulo veri. Si sceglie dove (tutto,
  /// la pagina, alcune pagine o una zona). Il risultato e' una copia in una
  /// scheda nuova, salvata subito: l'originale non cambia e la modifica e'
  /// una sola, quindi Annulla e Ripeti restano attivi.
  Future<void> _makeFillable(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      session.finishInk();
      final count = session.document.pageCount;
      final current = (tab.viewer?.currentPage ?? 0).clamp(0, count - 1);
      final scope = await askFillableScope(context,
          pageCount: count, currentPage: current);
      if (scope == null || !mounted) return;
      final bytes = Uint8List.fromList(session.bytes);
      final document = session.document.openAppended(bytes);
      var pages = scope.pages ?? [for (var i = 0; i < count; i++) i];
      PdfRect? zone;
      if (scope.zone) {
        final pick = await pickPageZone(
          context,
          name: tab.title,
          bytes: bytes,
          document: document,
          initialPage: current,
        );
        if (pick == null || !mounted) return;
        pages = [pick.page];
        zone = pick.region;
      }
      _toast('Cerco le righe su cui scrivere…',
          duration: const Duration(seconds: 4));
      final found = await findFillableSpots(document, pages, zone: zone);
      if (!mounted) return;
      final total =
          found.spots.values.fold<int>(0, (sum, list) => sum + list.length);
      if (total == 0) {
        _toast(found.failed.isEmpty
            ? 'Non ho trovato righe su cui scrivere.'
            : 'Pagine non lette: ${found.failed.map((i) => i + 1).join(', ')}.');
        return;
      }
      // L'originale sale nei recenti: la copia compilabile gli sta sopra.
      if ((tab.originPath?.isNotEmpty ?? false) || tab.cachePath != null) {
        await _recents.add(
            title: tab.title,
            path: tab.originPath,
            cachePath: tab.cachePath,
            bookmark: tab.originBookmark,
            uri: tab.originUri);
      } else {
        await _snapshotOpenedDocument(tab, bytes);
      }
      if (!mounted) return;
      _readOnly = false;
      final copy = DocumentTab.document(
        title: fillableTabTitle(tab.title),
        bytes: bytes,
        preferences: _prefs,
        initiallyDirty: true,
      );
      final copySession = copy.session;
      if (copySession == null) {
        throw StateError('scheda della copia senza sessione');
      }
      copySession.apply((editor) => applyFillable(editor, found.spots));
      _addTab(copy);
      final unread = found.failed.isEmpty
          ? ''
          : ' Pagine non lette: ${found.failed.map((i) => i + 1).join(', ')}.';
      _toast('$total campi aggiunti. Annulla e Ripeti sono attivi.$unread');
      // Il file nuovo si salva subito, cosi' compare nei recenti accanto
      // all'originale.
      await _save(copy);
    } catch (e) {
      AppDevTools.instance.addLog('make fillable failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast('Campi non aggiunti: ${openErrorSummary(e)}');
    }
  }

  /// Mette la filigrana su ogni pagina (o dalla pagina scelta in poi), come una
  /// sola modifica che si può annullare.
  Future<void> _addWatermark(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    try {
      final options = await showWatermarkDialog(context,
          pageCount: session.document.pageCount);
      if (options == null || !mounted) return;
      session.finishInk();
      final changed = session.apply((e) => applyWatermark(e, options));
      _toast(changed ? 'Filigrana aggiunta.' : 'Nessuna pagina da marcare.');
    } catch (e) {
      AppDevTools.instance.addLog('watermark failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast('Filigrana non aggiunta: ${openErrorSummary(e)}');
    }
  }

  /// Nel PDF non c'è testo: se l'OCR è disponibile lo propone, altrimenti lo
  /// dice e basta. L'OCR apre una copia con il testo in una scheda nuova, da
  /// cui si può esportare di nuovo.
  Future<void> _offerOcrBeforeText() async {
    if (!OnDeviceOcr.isSupported) {
      _toast('Nel PDF non c\'è testo da salvare.');
      return;
    }
    final run = await showPdfDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const ValueKey('export-text-ocr-dialog'),
        title: const Text('Nel PDF non c\'è testo'),
        content: const Text(
            'Sembra una scansione: contiene solo immagini. Per salvarlo come '
            'testo, prima va letto con l\'OCR. Alla fine si apre una copia '
            'con il testo, da cui puoi esportare di nuovo.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(appL10n(context).cancel),
          ),
          PdfDialogSubmit.action(
            onSubmit: () => Navigator.of(context).pop(true),
            child: FilledButton(
              key: const ValueKey('export-text-ocr-run'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Fai l\'OCR'),
            ),
          ),
        ],
      ),
    );
    if (run == true && mounted) await _runOcr();
  }

  // --- form data exchange (FDF / XFDF / XDP) -------------------------------

  /// Imports form field values and comments from an FDF, XFDF or XDP file
  /// into [tab]'s document as one undoable edit - the reference viewer's Import Data and
  /// Import Comments in one. Comments already present (same /NM) are replaced
  /// rather than duplicated.
  Future<void> _importFormData(DocumentTab tab) async {
    final session = tab.session;
    if (session == null) return;
    final l10n = appL10n(context);
    final (String, Uint8List)? picked;
    try {
      picked = await pickFormDataFile(l10n.fileTypeFormData);
    } catch (e) {
      if (mounted) {
        _toast(l10n.editorCouldNotImportFormData(
            l10n.fileTypeFormData, openErrorSummary(e)));
      }
      return;
    }
    if (picked == null || !mounted || !identical(tab.session, session)) return;
    final (name, bytes) = picked;
    _applyFormDataFile(tab, name, bytes);
  }

  /// Applies the FDF/XFDF/XDP file [bytes] (named [name]) to [tab]'s document
  /// as one undoable edit, toasting what it did.
  void _applyFormDataFile(DocumentTab tab, String name, Uint8List bytes) {
    final session = tab.session;
    if (session == null) return;
    final l10n = appL10n(context);
    try {
      // parse before touching the session, so a bad file changes nothing
      final xdp = pdfSniffExchangeFormat(bytes) == PdfExchangeFormat.xdp
          ? PdfXdpPackage.parse(bytes)
          : null;
      final data = xdp == null ? PdfFormData.parse(bytes) : null;
      session.finishInk();
      PdfFormDataImportResult? result;
      session.apply((editor) => result =
          xdp != null ? editor.importXdp(xdp) : editor.importFormData(data!));
      final imported = result!;
      AppDevTools.instance.addLog('form data import: $name - $imported');
      _toast(imported.changed
          ? l10n.editorImportedFormData(
              imported.filledFields.length +
                  (imported.xfaDatasetsReplaced ? 1 : 0),
              imported.annotationsAdded + imported.annotationsReplaced)
          : l10n.editorImportFormDataNothing);
    } catch (e) {
      AppDevTools.instance.addLog('form data import failed: $name - $e',
          level: DevLogLevel.error);
      if (mounted) {
        _toast(l10n.editorCouldNotImportFormData(name, openErrorSummary(e)));
      }
    }
  }

  /// Exports [tab]'s form field values and comments as FDF or XFDF, or the
  /// whole document as an XDP package ([format]). The current revision is
  /// used, so unsaved edits are included.
  Future<void> _exportFormData(
      DocumentTab tab, PdfExchangeFormat format) async {
    final session = tab.session;
    if (session == null) return;
    // include ink waiting for its auto-commit and the inline editor's text
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(Duration.zero);
    if (!mounted || !identical(tab.session, session)) return;
    session.finishInk();
    final l10n = appL10n(context);
    final pdfName = ensurePdfName(tab.title);
    final stem = pdfName.substring(0, pdfName.length - '.pdf'.length);
    try {
      final document = PdfDocument.open(Uint8List.fromList(session.bytes));
      final (bytes, extension, mimeType) = switch (format) {
        PdfExchangeFormat.fdf => (
            PdfFormData.of(document, targetFile: pdfName).toFdf(),
            'fdf',
            'application/vnd.fdf',
          ),
        PdfExchangeFormat.xfdf => (
            PdfFormData.of(document, targetFile: pdfName).toXfdf(),
            'xfdf',
            'application/vnd.adobe.xfdf',
          ),
        _ => (
            PdfXdpPackage.build(document),
            'xdp',
            'application/vnd.adobe.xdp+xml',
          ),
      };
      final result = await saveFormDataAs(
          context, bytes, '$stem.$extension', mimeType,
          extension: extension, typeLabel: l10n.fileTypeFormData);
      if (mounted && result.message != null) _toast(result.message!);
    } catch (e) {
      AppDevTools.instance.addLog('form data export failed: ${tab.title} - $e',
          level: DevLogLevel.error);
      if (mounted) _toast(l10n.editorCouldNotExport(tab.title));
    }
  }

  Future<void> _exportSelectedContentImage(
    BuildContext exportContext,
    DocumentTab tab,
    PdfSelectedContentImage image,
  ) async {
    final name = selectedContentImageFileName(tab.title, image.pageIndex + 1);
    final result = await saveImageBytesAs(
        exportContext, image.pngBytes, name, 'image/png',
        imageLabel: appL10n(exportContext).fileTypeImages);
    if (mounted && result.message != null) _toast(result.message!);
  }

  Future<void> _exportCustomStamps(
    BuildContext exportContext,
    List<PdfCustomStamp> stamps,
  ) async {
    final result = await exportCustomStampsAs(exportContext, stamps,
        stampLabel: appL10n(exportContext).fileTypeStampBundle);
    if (mounted && result.message != null) _toast(result.message!);
  }

  Future<List<PdfCustomStamp>?> _importCustomStamps(BuildContext _) async {
    try {
      return await importCustomStamps(appL10n(context).fileTypeStampBundle);
    } catch (e) {
      if (mounted) _toast(appL10n(context).editorCouldNotImportStamps('$e'));
      return null;
    }
  }

  // --- link actions --------------------------------------------------------

  /// GoTo and named page actions never reach here (the viewer follows them).
  /// URI links open in the system browser; anything else is surfaced.
  void _onAction(PdfAction action, PdfAnnotation annotation) {
    switch (action) {
      case PdfUriAction(:final uri):
        final parsed = Uri.tryParse(uri);
        if (parsed != null) {
          unawaited(_openExternal(parsed));
        } else {
          _toast(appL10n(context).editorInvalidLink(uri));
        }
      case PdfNamedAction(:final name):
        _toast(appL10n(context).editorNamedAction(name));
      case PdfJavaScriptAction():
        _toast(appL10n(context).editorJavaScriptIgnored);
      case PdfUnknownAction(:final type):
        _toast(appL10n(context).editorUnsupportedAction(type));
      case PdfGoToAction():
        break; // unreachable - handled by the viewer
    }
  }

  Future<void> _openExternal(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      if (mounted) _toast(appL10n(context).editorCouldNotOpenUrl('$url'));
    }
  }

  List<PdfAnnotationMenuItem> _annotationMenuActions(
      BuildContext context, PdfAnnotationMenuRequest request) {
    // Pagina vuota (niente selezionato): oltre a "Incolla", si può inserire
    // un'immagine dalla galleria/fotocamera/file.
    if (request.annotations.isEmpty) {
      return [
        PdfAnnotationMenuItem(
          key: const ValueKey('app-menu-insert-image'),
          label: 'Immagine dalla galleria…',
          icon: Icons.add_photo_alternate_outlined,
          onSelected: (request) =>
              _insertImageOnPage(request.controller, request.pageIndex),
        ),
      ];
    }
    // Una foto (o un timbro) selezionata: gli si da' una misura reale.
    final primary = request.primary;
    final items = <PdfAnnotationMenuItem>[
      if (primary != null &&
          request.annotations.length == 1 &&
          primary.subtype == 'Stamp' &&
          request.controller.canResizeSelected)
        PdfAnnotationMenuItem(
          key: const ValueKey('app-menu-apply-size'),
          label: 'Applica misura…',
          icon: Icons.straighten,
          onSelected: (request) => unawaited(_applySizeToSelection(request)),
        ),
    ];
    final contents = primary?.contents;
    if (contents == null || contents.isEmpty) return items;
    return [
      ...items,
      PdfAnnotationMenuItem(
        label: appL10n(context).editorCopyText,
        icon: Icons.copy_outlined,
        onSelected: (request) {
          Clipboard.setData(ClipboardData(text: contents));
          _toast(appL10n(context).editorAnnotationTextCopied);
        },
      ),
    ];
  }

  /// Se questo PDF e' nato da una foto aperta in precedenza (stessi byte), la
  /// ritrova e rimette "Misura della foto" nel menu.
  Future<void> _recallPhotoFor(DocumentTab tab, Uint8List pdfBytes) async {
    try {
      final photo = await recallPhotoSource(pdfBytes);
      if (photo == null || !mounted || !_tabs.contains(tab)) return;
      if (tab.sourcePhoto != null) return;
      tab.sourcePhoto = photo;
      setState(() {});
    } catch (_) {}
  }

  /// "Misura della foto": rifa' la pagina di una foto aperta come documento
  /// con la misura scelta (predefinita o personalizzata): la foto resta a
  /// grandezza vera al centro del foglio.
  Future<void> _setPhotoSize(DocumentTab tab) async {
    final photo = tab.sourcePhoto;
    if (photo == null) return;
    final session = tab.session;
    if (session != null && session.revisionCount > 1) {
      final go = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Rifare la pagina?'),
          content: const Text('La pagina si ricostruisce dalla foto con la '
              'nuova misura: le modifiche fatte sul documento andranno perse.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(appL10n(context).cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Continua'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    final choice = await showApplyPhotoSizeDialog(
      context,
      title: 'Misura della foto',
      allowExact: false,
      pickStandard: _pickStandardSize,
    );
    if (choice == null || !mounted) return;
    try {
      final size = StandardSize('custom', 'Misura scelta',
          StandardSizeGroup.other, choice.widthMm, choice.heightMm);
      final bytes = await imageBytesToPdfAsync(photo, size: size);
      if (!mounted || !_tabs.contains(tab)) return;
      unawaited(rememberPhotoSource(bytes, photo));
      final replacement = DocumentTab.document(
        title: tab.title,
        bytes: bytes,
        preferences: _prefs,
        originPath: tab.originPath,
        originBookmark: tab.originBookmark,
      );
      replacement.sourcePhoto = photo;
      _replaceLoadingTab(tab, replacement);
      _toast('Foto portata a ${choice.widthMm.toStringAsFixed(0)} × '
          '${choice.heightMm.toStringAsFixed(0)} mm');
    } catch (error, stack) {
      AppLog.instance.error('Misura della foto', '$error', stack);
      if (mounted) _toast('Misura non applicata: ${openErrorSummary(error)}');
    }
  }

  /// "Applica misura": porta la foto selezionata a una misura reale
  /// (predefinita o personalizzata), con lo stesso centro di prima.
  Future<void> _applySizeToSelection(PdfAnnotationMenuRequest request) async {
    final editing = request.controller;
    final annotation = request.primary;
    if (annotation == null || request.slots.isEmpty) return;
    final page = request.slots.last.$1;
    final rotation = editing.pageAt(page).rotation;
    final turned = rotation % 180 != 0;
    final rect = annotation.rect;
    final choice = await showApplyPhotoSizeDialog(
      context,
      currentWidthMm: pointsToMm(turned ? rect.height : rect.width),
      currentHeightMm: pointsToMm(turned ? rect.width : rect.height),
      pickStandard: _pickStandardSize,
    );
    if (choice == null || !mounted) return;
    final target =
        resizedPhotoRect(current: rect, pageRotation: rotation, choice: choice);
    editing.resizeSelected(target);
    final w = pointsToMm(turned ? target.height : target.width);
    final h = pointsToMm(turned ? target.width : target.height);
    _toast(
        'Foto portata a ${w.toStringAsFixed(1)} × ${h.toStringAsFixed(1)} mm');
  }

  /// Sceglie un'immagine (galleria, fotocamera o file) e la mette al centro
  /// della pagina [page]; poi si sposta e si ridimensiona con Seleziona.
  Future<void> _insertImageOnPage(
      PdfEditingController editing, int page) async {
    final bytes = await pickImageBytesFromSource(context);
    if (bytes == null || bytes.isEmpty || !mounted) return;
    if (page < 0 || page >= editing.document.pageCount) return;
    final box = editing.pageAt(page).cropBox;
    final ok = await editing.placeImageAsync(
      page,
      (box.left + box.right) / 2,
      (box.bottom + box.top) / 2,
      bytes,
    );
    if (!mounted) return;
    if (!ok) _toast('Immagine non valida o formato non supportato');
  }

  /// Shows a transient message. [duration] overrides the default for the rare
  /// toast that carries something to read rather than to acknowledge (an error
  /// with the platform's reason in it).
  void _toast(String message, {Duration? duration}) {
    // Toasts are transient; mirroring them into the devtools log keeps a
    // history (and puts them in the exported snapshot).
    AppDevTools.instance.addLog('toast: $message');
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: pdfFloatingToastMargin(context),
        duration: duration ?? const Duration(seconds: 2),
      ));
  }

  bool get _usesAppleShortcuts =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.iOS;

  bool get _usesCompactAppMenu => switch (defaultTargetPlatform) {
        TargetPlatform.macOS ||
        TargetPlatform.windows ||
        TargetPlatform.linux =>
          true,
        _ => false,
      };

  bool get _usesMobileShare =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.iOS => true,
        _ => false,
      };

  double _appMenuItemHeight({bool twoLine = false}) => !_usesCompactAppMenu
      ? kMinInteractiveDimension
      : twoLine
          ? _compactRecentMenuItemHeight
          : _compactAppMenuItemHeight;

  bool get _showsSelectionCopyAction => switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.fuchsia =>
          true,
        TargetPlatform.macOS ||
        TargetPlatform.windows ||
        TargetPlatform.linux =>
          false,
      };

  String _menuShortcut(String key, {bool shift = false}) => _usesAppleShortcuts
      ? '${shift ? '⇧' : ''}⌘$key'
      : 'Ctrl+${shift ? 'Shift+' : ''}$key';

  /// The app menu's plain rows, grouped by the section they belong to.
  ///
  /// These descriptors are the single list behind two surfaces: the menu
  /// renders them, and [_paletteCommands] indexes them, so an action added
  /// here reaches both without a second registration. The two rows that are
  /// not plain - Open Recent (a submenu) and Read-only (a switch) - are
  /// assembled around them.
  List<_MenuAction> _fileActions() {
    final l = appL10n(context);
    return [
      _MenuAction(
        id: 'new-document',
        icon: Icons.note_add_outlined,
        title: l.editorMenuNewDocument,
        shortcut: _menuShortcut('N'),
        run: () => unawaited(_newDocument()),
      ),
      _MenuAction(
        id: 'new-window',
        icon: Icons.open_in_new,
        title: l.editorMenuNewWindow,
        shortcut: _menuShortcut('N', shift: true),
        unavailableReason:
            widget.onNewWindow == null ? 'Non disponibile qui' : null,
        run: _newWindow,
      ),
      _MenuAction(
        id: 'scan-document',
        icon: Icons.document_scanner_outlined,
        title: l.editorMenuScanDocument,
        run: () => unawaited(_newDocumentFromScan()),
      ),
      _MenuAction(
        id: 'deferred-print',
        icon: Icons.schedule,
        title: 'Stampa differita…',
        searchTerms: const ['stampa', 'coda', 'differita', 'print queue'],
        run: () => unawaited(_openDeferredPrint()),
      ),
      _MenuAction(
        id: 'print-paced',
        requiresDocument: true,
        icon: Icons.format_list_numbered,
        title: 'Stampa a fogli…',
        searchTerms: const [
          'stampa',
          'fogli',
          'pagina',
          'una alla volta',
          'pausa',
          'inceppa',
        ],
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_print(tab, pacedOnly: true));
        },
      ),
      _MenuAction(
        id: 'photos-one-sheet',
        icon: Icons.photo_library_outlined,
        title: 'Foto su un solo foglio…',
        run: () => unawaited(_photosOnOneSheet()),
      ),
      _MenuAction(
        id: 'photos-to-pdf',
        icon: Icons.collections_outlined,
        title: 'Foto in PDF (una per pagina)…',
        run: () => unawaited(_photosToPdf()),
      ),
      _MenuAction(
        id: 'custom-sizes',
        icon: Icons.straighten,
        title: 'Misure personalizzate…',
        searchTerms: const ['misura', 'misure', 'dimensione', 'foto', 'nome'],
        run: () => unawaited(showCustomSizesDialog(context)),
      ),
      _MenuAction(
        id: 'open-comic',
        icon: Icons.auto_stories_outlined,
        title: 'Apri un fumetto (.cbz)…',
        run: () => unawaited(_openComic()),
      ),
      _MenuAction(
        id: 'open-epub',
        icon: Icons.menu_book_outlined,
        title: 'Apri un libro (.epub)…',
        run: () => unawaited(_openEpub()),
      ),
      _MenuAction(
        id: 'open-markdown',
        icon: Icons.article_outlined,
        title: 'Apri un file di testo (.md)…',
        run: () => unawaited(_openMarkdown()),
      ),
      _MenuAction(
        id: 'compose-sheet',
        icon: Icons.dashboard_customize_outlined,
        title: 'Componi foglio…',
        run: () => unawaited(_composeSheet()),
      ),
      _MenuAction(
        id: 'scanner-import',
        icon: Icons.scanner_outlined,
        title: 'Importa da scanner…',
        run: () => unawaited(_importFromScanner()),
      ),
      _MenuAction(
        id: 'open',
        icon: Icons.folder_open,
        title: l.editorMenuOpen,
        shortcut: _menuShortcut('O'),
        run: () => unawaited(_pickAndOpen()),
      ),
    ];
  }

  /// Actions on the open document. Every one needs a document, so they carry
  /// `requiresDocument` rather than being built conditionally: the menu drops
  /// them when there is nothing open, while the palette lists them dimmed
  /// with the reason - "where is it?" deserves an answer, not a gap.
  List<_MenuAction> _documentActions() {
    final l = appL10n(context);
    return [
      _MenuAction(
        id: 'save',
        requiresDocument: true,
        icon: Icons.save_outlined,
        title: 'Salva',
        shortcut: _menuShortcut('S'),
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_save(tab));
        },
      ),
      _MenuAction(
        id: 'save-as',
        requiresDocument: true,
        icon: Icons.save_as_outlined,
        title: l.editorMenuSaveAs,
        shortcut: _menuShortcut('S', shift: true),
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_save(tab, saveAs: true));
        },
      ),
      _MenuAction(
        id: 'reduce-file-size',
        requiresDocument: true,
        icon: Icons.compress_outlined,
        title: l.editorMenuReduceFileSize,
        searchTerms: const [
          'compress',
          'shrink',
          'make smaller',
          'compresser',
          '圧縮',
          'ضغط',
        ],
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_reduceFileSize(tab));
        },
      ),
      _MenuAction(
        id: 'print',
        requiresDocument: true,
        icon: Icons.print_outlined,
        title: l.editorMenuPrint,
        shortcut: _menuShortcut('P'),
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_print(tab));
        },
      ),
      _MenuAction(
        id: 'read-aloud',
        requiresDocument: true,
        icon: ReadAloud.instance.speaking.value
            ? Icons.volume_off_outlined
            : Icons.volume_up_outlined,
        title: ReadAloud.instance.speaking.value
            ? _readAloudTexts().stop
            : _readAloudTexts().page,
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_readPageAloud(tab));
        },
      ),
      _MenuAction(
        id: 'export-image',
        requiresDocument: true,
        icon: Icons.image_outlined,
        title: l.editorMenuExportImage,
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_exportImage(tab));
        },
      ),
      _MenuAction(
        id: 'export-text',
        requiresDocument: true,
        icon: Icons.text_snippet_outlined,
        title: 'Esporta come testo semplice (.txt)…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_exportText(tab));
        },
      ),
      _MenuAction(
        id: 'export-word',
        requiresDocument: true,
        icon: Icons.article_outlined,
        title: 'Esporta come Word (.docx)…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_exportWord(tab));
        },
      ),
      _MenuAction(
        id: 'open-in-word',
        requiresDocument: true,
        icon: Icons.open_in_new,
        title: 'Apri in Word…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_openInWord(tab));
        },
      ),
      _MenuAction(
        id: 'export-excel',
        requiresDocument: true,
        icon: Icons.table_chart_outlined,
        title: 'Esporta come Excel (.xlsx)…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_exportExcel(tab));
        },
      ),
      _MenuAction(
        id: 'export-csv',
        requiresDocument: true,
        icon: Icons.table_rows_outlined,
        title: 'Esporta come CSV (.csv)…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_exportCsv(tab));
        },
      ),
      _MenuAction(
        id: 'open-in-excel',
        requiresDocument: true,
        icon: Icons.open_in_new,
        title: 'Apri in Excel…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_openInExcel(tab));
        },
      ),
      _MenuAction(
        id: 'export-excel-zone',
        requiresDocument: true,
        icon: Icons.crop_free,
        title: 'Esporta una zona come Excel (.xlsx)…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_exportExcelZone(tab));
        },
      ),
      _MenuAction(
        id: 'number-pages',
        requiresDocument: true,
        icon: Icons.format_list_numbered,
        title: 'Numera le pagine…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_numberPages(tab));
        },
      ),
      _MenuAction(
        id: 'remove-strip',
        requiresDocument: true,
        icon: Icons.compress,
        title: 'Togli spazio vuoto…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_removePageStrip(tab));
        },
      ),
      _MenuAction(
        id: 'watermark',
        requiresDocument: true,
        icon: Icons.water_drop_outlined,
        title: 'Filigrana…',
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_addWatermark(tab));
        },
      ),
      _MenuAction(
        id: 'remove-password',
        requiresDocument: true,
        unavailableReason: _active?.session?.document.cos.isEncrypted == true
            ? null
            : 'Il PDF non ha una password',
        icon: Icons.lock_open,
        title: 'Togli la password…',
        searchTerms: const [
          'password',
          'protetto',
          'protezione',
          'cifrato',
          'sblocca',
          'togli',
          'condividi'
        ],
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_removePassword(tab));
        },
      ),
      _MenuAction(
        id: 'manage-signatures',
        requiresDocument: true,
        icon: Icons.history_edu_outlined,
        title: 'Gestisci firme…',
        searchTerms: const [
          'gestisci',
          'firma',
          'firme',
          'modifica',
          'cambia',
          'elimina',
          'rinomina'
        ],
        run: () {
          final session = _active?.session;
          if (session != null) unawaited(_editSignatures(session));
        },
      ),
      _MenuAction(
        id: 'make-fillable',
        requiresDocument: true,
        icon: Icons.edit_note,
        title: 'Rendi compilabile…',
        searchTerms: const [
          'campi',
          'moduli',
          'righe',
          'compila',
          'compilare',
          'compilabile',
          'acroform',
          'scansione'
        ],
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_makeFillable(tab));
        },
      ),
      _MenuAction(
        id: 'photo-size',
        requiresDocument: true,
        unavailableReason:
            _active?.sourcePhoto == null ? 'Solo per le foto' : null,
        icon: Icons.straighten,
        title: 'Misura della foto…',
        searchTerms: const ['misura', 'foto', 'grandezza', 'carta', '10x15'],
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_setPhotoSize(tab));
        },
      ),
      _MenuAction(
        id: 'import-form-data',
        requiresDocument: true,
        sheet: _SheetPlacement.formData,
        icon: Icons.input_outlined,
        title: l.editorMenuImportFormData,
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_importFormData(tab));
        },
      ),
      for (final (id, format, title) in [
        ('export-fdf', PdfExchangeFormat.fdf, l.editorMenuExportFdf),
        ('export-xfdf', PdfExchangeFormat.xfdf, l.editorMenuExportXfdf),
        ('export-xdp', PdfExchangeFormat.xdp, l.editorMenuExportXdp),
      ])
        _MenuAction(
          id: id,
          requiresDocument: true,
          sheet: _SheetPlacement.formData,
          icon: Icons.output_outlined,
          title: title,
          run: () {
            final tab = _active;
            if (tab != null) unawaited(_exportFormData(tab, format));
          },
        ),
      _MenuAction(
        id: 'digital-signature',
        requiresDocument: true,
        icon: Icons.verified_user_outlined,
        title: _digitallySigning
            ? l.editorMenuDigitallySigning
            : l.editorMenuDigitallySign,
        enabled: !_digitallySigning,
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_digitallySign(tab));
        },
      ),
      _MenuAction(
        id: 'ocr',
        requiresDocument: true,
        icon: Icons.document_scanner_outlined,
        title: '🟩 OCR lento…',
        run: () => unawaited(_runOcr()),
      ),
      _MenuAction(
        id: 'ocr-fast',
        requiresDocument: true,
        icon: Icons.bolt,
        title: '🟥 OCR veloce…',
        run: () => unawaited(_runOcr(fast: true)),
      ),
      _MenuAction(
        id: 'ocr-redo',
        requiresDocument: true,
        icon: Icons.restart_alt,
        title: 'Rifai OCR da capo…',
        run: () => unawaited(_runOcr(redo: true)),
      ),
      _MenuAction(
        id: 'open-without-ocr',
        requiresDocument: true,
        unavailableReason:
            _active?.preOcrBytes == null ? 'Solo dopo un OCR' : null,
        icon: Icons.image_outlined,
        title: 'Apri originale senza OCR',
        run: () {
          final tab = _active;
          if (tab != null) _openWithoutOcr(tab);
        },
      ),
      _MenuAction(
        id: 'compare',
        requiresDocument: true,
        icon: Icons.compare_arrows,
        title: l.editorMenuCompareWith,
        run: _compareWith,
      ),
      _MenuAction(
        id: 'insert-document',
        requiresDocument: true,
        icon: Icons.post_add_outlined,
        title: l.editorMenuInsertDocument,
        // Inserting pages edits the document, so it goes with read-only.
        hiddenWhenReadOnly: true,
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_insertDocument(tab));
        },
      ),
      _MenuAction(
        id: 'insert-scan',
        requiresDocument: true,
        icon: Icons.add_a_photo_outlined,
        title: l.editorMenuInsertScan,
        // Inserting pages edits the document, so it goes with read-only.
        hiddenWhenReadOnly: true,
        run: () {
          final tab = _active;
          if (tab != null) unawaited(_insertScan(tab));
        },
      ),
    ];
  }

  List<_MenuAction> _appActions() => [
        _MenuAction(
          id: 'settings',
          icon: Icons.settings_outlined,
          title: appL10n(context).editorMenuSettings,
          run: () => showAppSettings(
            context,
            prefs: _prefs,
            recents: _recents,
            onOpenDevTools: kDevToolsEnabled ? _toggleDevTools : null,
            autoOcr: _autoOcr,
          ),
        ),
        // Aggiornamenti: accanto a Impostazioni (aggiornamenti dell'app e
        // informazioni, nella stessa schermata).
        _MenuAction(
          id: 'updates',
          icon: Icons.system_update_outlined,
          title: appUpdatesPlusTitle(context),
          run: () {
            if (!_updates.supported) {
              AppLog.instance.error('Aggiornamenti',
                  'Non disponibili su questo sistema (${defaultTargetPlatform.name})');
              _toast('Gli aggiornamenti su questo sistema arrivano da '
                  'fuori dall\'app (store o pacchetto), non da qui.');
              return;
            }
            unawaited(showAppUpdates(
              context,
              updates: _updates,
              updateInstaller: _updateInstaller,
            ));
          },
        ),
      ];

  /// Tutto cio' che si puo' fare, nell'ordine in cui lo si sfoglia: le azioni
  /// del menu, gli strumenti della barra, i pannelli, le opzioni di vista, i
  /// file recenti. E' l'elenco del campo "Cerca" e anche quello del menu: ogni
  /// voce porta con se' la macroarea in cui sta nel menu.
  List<AppCommand> _paletteCommands() => [
        for (final e in _commandEntries()) e.command,
      ];

  /// La macroarea del menu in cui sta una voce di menu.
  String _menuAreaOf(_MenuAction action) {
    if (action.sheet == _SheetPlacement.formData) return 'sign';
    return switch (action.id) {
      'new-document' ||
      'new-window' ||
      'scan-document' ||
      'photos-one-sheet' ||
      'photos-to-pdf' ||
      'custom-sizes' ||
      'open-comic' ||
      'open-epub' ||
      'open-markdown' ||
      'scanner-import' ||
      'compose-sheet' =>
        'create',
      'open' ||
      'save' ||
      'save-as' ||
      'reduce-file-size' ||
      'remove-password' =>
        'file',
      'read-aloud' => 'view',
      'insert-document' ||
      'insert-scan' ||
      'number-pages' ||
      'remove-strip' ||
      'watermark' ||
      'photo-size' ||
      'compare' =>
        'pages',
      'digital-signature' ||
      'manage-signatures' ||
      'import-form-data' ||
      'make-fillable' =>
        'sign',
      'ocr' || 'ocr-fast' || 'ocr-redo' || 'open-without-ocr' => 'ocr',
      'export-image' ||
      'export-text' ||
      'export-word' ||
      'export-excel' ||
      'export-excel-zone' ||
      'export-csv' ||
      'open-in-word' ||
      'open-in-excel' =>
        'export',
      'print' || 'deferred-print' || 'print-paced' => 'share',
      'settings' || 'updates' => 'app',
      _ => 'other',
    };
  }

  /// Il blocco (sottogruppo di funzioni simili) di una voce, dentro la sua
  /// macroarea. L'ordine dei blocchi e' in `_menuSectionOrder`.
  String? _menuSectionOf(String id) => switch (id) {
        'new-document' || 'new-window' => 'Da zero',
        'scan-document' || 'scanner-import' => 'Da fotocamera e scanner',
        'photos-to-pdf' ||
        'photos-one-sheet' ||
        'compose-sheet' ||
        'custom-sizes' =>
          'Da foto',
        'open-comic' || 'open-epub' || 'open-markdown' => 'Da altri formati',
        'open' => 'Aprire',
        'save' || 'save-as' || 'reduce-file-size' || 'remove-password' =>
          'Salvare',
        'read-aloud' => 'Ascolto',
        'insert-document' || 'insert-scan' => 'Aggiungere pagine',
        'number-pages' ||
        'watermark' ||
        'remove-strip' =>
          'Ritoccare le pagine',
        'photo-size' || 'compare' => 'Misura e confronto',
        'digital-signature' || 'manage-signatures' => 'Firmare',
        'import-form-data' || 'make-fillable' => 'Compilare moduli',
        'export-image' || 'export-text' => 'Immagini e testo',
        'export-word' ||
        'export-excel' ||
        'export-excel-zone' ||
        'export-csv' =>
          'Word ed Excel',
        'open-in-word' || 'open-in-excel' => 'In un\'altra app',
        'print' || 'deferred-print' || 'print-paced' => 'Stampare',
        'share' || 'whatsapp' || 'whatsapp-contact' => 'Inviare',
        'settings' => 'Preferenze',
        'updates' => 'Novita\'',
        _ => null,
      };

  List<_MenuEntry> _commandEntries() {
    final l = appL10n(context);
    final tab = _active;
    final session = tab?.session;
    final hasDocument = session != null;
    final entries = <_MenuEntry>[];
    // Il nome della macroarea e quello del blocco trovano tutte le voci che
    // contengono: scrivendo "firma" escono anche tutte quelle di "Compila e
    // firma", scrivendo "ocr" tutte quelle del gruppo OCR.
    void add(AppCommand command, String area,
        {String? section, bool toggle = false}) {
      final areaTitle = _menuAreaTitles[area];
      final extra = [
        if (areaTitle != null) areaTitle,
        if (section != null && section.isNotEmpty) section,
      ];
      // Il percorso nel menu, dalla macroarea al comando: nella ricerca si
      // apre col + a destra di ogni risultato.
      final found = AppCommand(
        id: command.id,
        label: command.label,
        icon: command.icon,
        source: command.source,
        run: command.run,
        shortcut: command.shortcut,
        subtitle: command.subtitle,
        enabled: command.enabled,
        disabledReason: command.disabledReason,
        selected: command.selected,
        searchTerms: [...command.searchTerms, ...extra],
        path: [...extra, command.label],
      );
      entries
          .add((command: found, area: area, section: section, toggle: toggle));
    }

    AppCommand plain(
            String id, IconData icon, String label, VoidCallback run) =>
        AppCommand(
          id: id,
          label: label,
          icon: icon,
          source: l.paletteSourceMenu,
          run: run,
        );

    for (final action in [
      ..._fileActions(),
      ..._documentActions(),
      ..._appActions(),
    ]) {
      final needsDocument = action.requiresDocument && !hasDocument;
      final blockedByReadOnly = action.hiddenWhenReadOnly && _readOnly;
      add(
        AppCommand(
          id: 'menu-${action.id}',
          label: action.title,
          icon: action.icon,
          source: l.paletteSourceMenu,
          shortcut: action.shortcut,
          enabled: action.enabled &&
              action.unavailableReason == null &&
              !needsDocument &&
              !blockedByReadOnly,
          // Only the two structural reasons are worth spelling out; an action
          // that is momentarily busy (a signature in flight) says nothing
          // rather than blaming the wrong thing.
          disabledReason: action.unavailableReason ??
              (needsDocument
                  ? l.paletteNeedsDocument
                  : blockedByReadOnly
                      ? l.editorMenuReadOnly
                      : null),
          searchTerms: action.searchTerms,
          run: action.run,
        ),
        _menuAreaOf(action),
        section: _menuSectionOf(action.id),
      );
    }

    // Ogni sezione delle Impostazioni e' una voce: si apre la schermata con
    // quella sezione gia' aperta.
    for (final (index, title) in const [
      'Home e barra in basso',
      'Aspetto e lingua',
      'File recenti',
      'Salvataggio',
      'Strumenti',
      'Testo e firme',
      'Sistema',
    ].indexed) {
      add(
        plain(
            'menu-settings-section-$index',
            Icons.tune_outlined,
            title,
            () => showAppSettings(
                  context,
                  prefs: _prefs,
                  recents: _recents,
                  onOpenDevTools: kDevToolsEnabled ? _toggleDevTools : null,
                  autoOcr: _autoOcr,
                  initialSection: title,
                )),
        'app',
        section: 'Impostazioni',
      );
    }
    add(
      plain('menu-composer', Icons.account_tree_outlined, 'Componi il menu',
          () => unawaited(_openMenuComposer())),
      'app',
      section: 'Menu',
    );
    add(
      plain('menu-performance', Icons.speed_outlined, 'Prestazioni',
          () => unawaited(showPerformance(context))),
      'app',
      section: 'Diagnostica',
    );
    add(
      plain('menu-app-log', Icons.receipt_long_outlined, 'Log e problemi',
          () => unawaited(showAppLog(context))),
      'app',
      section: 'Diagnostica',
    );

    // Reachable from Settings > About rather than the menu itself, so it
    // names Settings as its source instead of claiming a menu row it has not
    // got.
    add(
      AppCommand(
        id: 'whats-new',
        label: l.whatsNew,
        icon: Icons.new_releases_outlined,
        source: l.settingsTitle,
        run: () => unawaited(showWhatsNew(context)),
      ),
      'app',
      section: 'Novita\'',
    );
    add(
      plain(
          'menu-open-with-rank',
          Icons.vertical_align_top,
          'Porta DartPDF in cima ad "Apri con"',
          () => unawaited(_showOpenWithRank())),
      'app',
      section: 'Preferenze',
    );

    if (hasDocument) {
      add(
        AppCommand(
          id: 'menu-read-only',
          label: l.editorMenuReadOnly,
          icon: Icons.visibility_outlined,
          source: l.paletteSourceMenu,
          selected: _readOnly,
          run: () => setState(() {
            _readOnlyChoice = !_readOnly;
            _active?.readMode = _readOnlyChoice;
          }),
        ),
        'view',
        section: 'Modalita\'',
        toggle: true,
      );
    }

    // Copia del testo selezionato: su telefono e' anche un pulsante nella
    // barra, su desktop c'e' Ctrl+C. Nel menu e nella ricerca c'e' su tutti i
    // sistemi, allo stesso posto.
    if (session != null && tab?.viewer != null) {
      final viewer = tab!.viewer!;
      add(
        AppCommand(
          id: 'menu-copy-selection',
          label: 'Copia il testo selezionato',
          icon: Icons.copy,
          source: l.paletteSourceMenu,
          enabled: viewer.hasSelection,
          disabledReason: 'Seleziona prima del testo nella pagina',
          shortcut: _menuShortcut('C'),
          run: () async {
            await viewer.copySelection();
            if (!mounted) return;
            _toast(appL10n(context).editorCopiedToClipboard);
          },
        ),
        'tools',
        section: 'Seleziona',
      );
    }

    // Ridimensionare le pagine: nel menu e nella ricerca, oltre che nel menu
    // delle miniature. La pagina che si sta guardando, oppure tutte.
    if (session != null && tab != null) {
      Future<void> resize({required bool all}) async {
        final count = session.document.pageCount;
        if (count == 0) return;
        final current =
            (tab.viewer?.currentPage ?? 0).clamp(0, count - 1).toInt();
        final targets = all ? [for (var i = 0; i < count; i++) i] : [current];
        // parte dalla misura della pagina che si sta guardando, com'e' mostrata
        final page = session.pageAt(current);
        final box = page.cropBox;
        final turned = page.rotation % 180 != 0;
        final request = await showPdfPageResizeDialog(
          context,
          width: turned ? box.height : box.width,
          height: turned ? box.width : box.height,
          pageCount: targets.length,
        );
        if (request == null || !mounted) return;
        final changed = session.resizePages(
            targets, request.width, request.height,
            mode: request.mode);
        _toast(changed
            ? (targets.length == 1
                ? 'Pagina ridimensionata'
                : '${targets.length} pagine ridimensionate')
            : 'Le pagine hanno già questa misura');
      }

      // Tutte le pagine alla misura della pagina che si sta guardando, com'e'
      // mostrata (stesso adattamento del ridimensionamento, senza finestra).
      Future<void> sameSize() async {
        final count = session.document.pageCount;
        if (count < 2) {
          _toast('Serve un documento con più pagine');
          return;
        }
        final current =
            (tab.viewer?.currentPage ?? 0).clamp(0, count - 1).toInt();
        final page = session.pageAt(current);
        final box = page.cropBox;
        final turned = page.rotation % 180 != 0;
        final changed = session.resizePages(
          [
            for (var i = 0; i < count; i++)
              if (i != current) i,
          ],
          turned ? box.height : box.width,
          turned ? box.width : box.height,
        );
        _toast(changed
            ? 'Pagine portate alla misura della pagina ${current + 1}'
            : 'Le pagine hanno già la stessa misura');
      }

      // Una sola voce per misura e verso del foglio.
      Future<void> resizeMenu() async {
        final count = session.document.pageCount;
        final current =
            (tab.viewer?.currentPage ?? 0).clamp(0, count - 1).toInt();
        var turnAll = false;
        final choice = await showPdfDialog<String>(
          context: this.context,
          builder: (dialogContext) => StatefulBuilder(
            builder: (dialogContext, setDialogState) {
              Widget option(String id, IconData icon, String label) => ListTile(
                    key: ValueKey('resize-$id'),
                    leading: Icon(icon),
                    title: Text(label),
                    onTap: () => Navigator.of(dialogContext).pop(id),
                  );
              return SimpleDialog(
                title: const Text('Ridimensiona'),
                children: [
                  option('page', Icons.aspect_ratio, 'Misura di questa pagina…'),
                  if (count > 1) ...[
                    option(
                        'all', Icons.aspect_ratio, 'Misura di tutte le pagine…'),
                    option('same', Icons.copy_all_outlined,
                        'Tutte uguali a questa'),
                  ],
                  const Divider(),
                  option('left', Icons.rotate_left, 'Gira a sinistra'),
                  option('right', Icons.rotate_right, 'Gira a destra'),
                  option('half', Icons.cached, 'Capovolgi (180°)'),
                  if (count > 1)
                    CheckboxListTile(
                      key: const ValueKey('resize-turn-all'),
                      title: const Text('Gira tutte le pagine'),
                      value: turnAll,
                      onChanged: (v) =>
                          setDialogState(() => turnAll = v ?? false),
                    ),
                ],
              );
            },
          ),
        );
        if (choice == null || !mounted) return;
        final degrees = {'left': -90, 'right': 90, 'half': 180}[choice];
        if (degrees != null) {
          session.rotatePages(
              turnAll ? [for (var i = 0; i < count; i++) i] : [current],
              degrees);
        } else if (choice == 'same') {
          await sameSize();
        } else {
          await resize(all: choice == 'all');
        }
      }

      // Ritaglia le pagine guardando l'immagine di ognuna: al contenuto
      // (toglie i margini vuoti) o senza intestazioni e piè di pagina. Una
      // sola modifica, quindi un solo Annulla.
      Future<void> cropAll(PageCropKind kind) async {
        final count = session.document.pageCount;
        _toast('Guardo le pagine…', duration: const Duration(seconds: 6));
        try {
          final boxes = await cropPagesByImage(session.document, kind);
          if (!mounted) return;
          final changed = boxes.isNotEmpty && session.cropPages(boxes);
          _toast(changed
              ? (kind == PageCropKind.content
                  ? 'Ritagliate ${boxes.length} pagine su $count'
                  : 'Tolti intestazione e piè di pagina su ${boxes.length} pagine')
              : (kind == PageCropKind.content
                  ? 'Niente da ritagliare'
                  : 'Nessuna intestazione o piè di pagina trovati'));
        } catch (e) {
          AppDevTools.instance
              .addLog('crop failed: $e', level: DevLogLevel.error);
          if (mounted) _toast('Ritaglio non riuscito');
        }
      }

      // Riscrive il documento in un file pulito (tabella nuova, niente
      // oggetti orfani) e lo apre in una scheda, da salvare.
      Future<void> repair() async {
        session.finishInk();
        final bytes = Uint8List.fromList(session.bytes);
        _toast('Riparo il file…', duration: const Duration(seconds: 6));
        try {
          final result = await compute(repairPdfBytes, bytes);
          if (!mounted) return;
          _readOnly = false;
          _addTab(
              DocumentTab.document(
                title: '${tab.title} (riparato)',
                bytes: result.bytes,
                preferences: _prefs,
                initiallyDirty: true,
              ),
              createdKind: 'Riparato');
          _toast('File riparato: ${result.pages} pagine, '
              '${result.bytesBefore ~/ 1024} KB prima, '
              '${result.bytes.length ~/ 1024} KB dopo');
        } catch (e) {
          AppDevTools.instance
              .addLog('repair failed: $e', level: DevLogLevel.error);
          if (mounted) _toast('Non sono riuscito a riparare il file');
        }
      }

      // La pagina che si guarda diventa un PDF nuovo con un foglio per
      // tassello, aperto in una scheda.
      void tiles(int cols, int rows) {
        final count = session.document.pageCount;
        final current =
            (tab.viewer?.currentPage ?? 0).clamp(0, count - 1).toInt();
        try {
          final bytes = pageToTilesPdf(session.document, current, cols, rows);
          _readOnly = false;
          _addTab(
              DocumentTab.document(
                title: '${tab.title} (pagina ${current + 1}, tasselli)',
                bytes: bytes,
                preferences: _prefs,
              ),
              createdKind: 'Tasselli');
        } catch (e) {
          AppDevTools.instance
              .addLog('tiles failed: $e', level: DevLogLevel.error);
          _toast('Tasselli non creati');
        }
      }

      add(
        AppCommand(
          id: 'menu-resize',
          label: 'Ridimensiona…',
          icon: Icons.aspect_ratio,
          source: l.paletteSourceMenu,
          searchTerms: const [
            'misura',
            'carta',
            'A4',
            'formato',
            'adatta',
            'uguali',
            'stessa',
            'uniforma',
            'ruota',
            'gira',
            'capovolgi',
          ],
          run: () => unawaited(resizeMenu()),
        ),
        'pages',
        section: 'Ritoccare le pagine',
      );
      add(
        AppCommand(
          id: 'menu-crop-content',
          label: 'Ritaglia al contenuto',
          icon: Icons.crop,
          source: l.paletteSourceMenu,
          searchTerms: const ['ritaglia', 'margini', 'bordi', 'contenuto'],
          run: () => unawaited(cropAll(PageCropKind.content)),
        ),
        'pages',
        section: 'Ritoccare le pagine',
      );
      add(
        AppCommand(
          id: 'menu-crop-header-footer',
          label: 'Togli intestazioni e piè di pagina',
          icon: Icons.vertical_align_center,
          source: l.paletteSourceMenu,
          searchTerms: const ['ritaglia', 'intestazione', 'piè', 'pie', 'sopra'],
          run: () => unawaited(cropAll(PageCropKind.headerFooter)),
        ),
        'pages',
        section: 'Ritoccare le pagine',
      );
      add(
        AppCommand(
          id: 'menu-repair-pdf',
          label: 'Ripara il PDF',
          icon: Icons.build_outlined,
          source: l.paletteSourceMenu,
          searchTerms: const ['ripara', 'rovinato', 'danneggiato', 'corrotto'],
          run: () => unawaited(repair()),
        ),
        'pages',
        section: 'Ritoccare le pagine',
      );
      for (final split in tileSplitsFor(
        session.pageAt(0).cropBox.width,
        session.pageAt(0).cropBox.height,
      )) {
        add(
          AppCommand(
            id: 'menu-tiles-${split.cols}x${split.rows}',
            label: 'Esporta la pagina a tasselli: ${split.label}',
            icon: Icons.grid_view,
            source: l.paletteSourceMenu,
            searchTerms: const ['tasselli', 'poster', 'dividi', 'fogli', 'stampa'],
            run: () => tiles(split.cols, split.rows),
          ),
          'pages',
          section: 'Ritoccare le pagine',
        );
      }
    }

    // Guide, griglia, righelli e foglio diviso: stanno nel menu e nella
    // ricerca, non solo nel pulsante delle opzioni di vista.
    if (session != null) {
      final prefs = session.preferences;
      void guide(String id, IconData icon, String label, bool on,
              VoidCallback run, String section,
              {bool toggle = false}) =>
          add(
            AppCommand(
              id: id,
              label: label,
              icon: icon,
              source: l.paletteSourceMenu,
              selected: on,
              searchTerms: const [
                'guide',
                'griglia',
                'righello',
                'metà',
                'quarti'
              ],
              run: run,
            ),
            'view',
            section: section,
            toggle: toggle,
          );
      const guides = 'Guide e righelli';
      guide(
          'menu-guide-rulers',
          Icons.straighten,
          'Righelli di pagina (mm)',
          prefs.showPageRulers,
          () => prefs.showPageRulers = !prefs.showPageRulers,
          guides,
          toggle: true);
      guide(
          'menu-guide-grid',
          Icons.grid_on_outlined,
          'Griglia a quadretti',
          prefs.showSnapGrid,
          () => prefs.showSnapGrid = !prefs.showSnapGrid,
          guides,
          toggle: true);
      guide(
          'menu-guide-cursor-v',
          Icons.vertical_align_center,
          'Linea verticale del cursore',
          prefs.showVerticalCursorGuide,
          () => prefs.showVerticalCursorGuide = !prefs.showVerticalCursorGuide,
          guides,
          toggle: true);
      guide(
          'menu-guide-cursor-h',
          Icons.horizontal_rule,
          'Linea orizzontale del cursore',
          prefs.showHorizontalCursorGuide,
          () => prefs.showHorizontalCursorGuide =
              !prefs.showHorizontalCursorGuide,
          guides,
          toggle: true);
      const split = 'Foglio diviso';
      for (final (value, icon, label) in const [
        (0, Icons.crop_free, 'Foglio intero'),
        (1, Icons.horizontal_split_outlined, 'Metà orizzontale (alto e basso)'),
        (
          2,
          Icons.vertical_split_outlined,
          'Metà verticale (sinistra e destra)'
        ),
        (3, Icons.grid_view_outlined, 'In 4 parti'),
      ]) {
        guide(
            'menu-page-division-$value',
            icon,
            label,
            prefs.pageDivision == value,
            () => prefs.pageDivision = value,
            split);
      }
      guide(
          'menu-guides-dialog',
          Icons.tune,
          'Misura dei quadretti e altre guide…',
          false,
          () => unawaited(
              showPdfEditingGuidesDialog(context, preferences: prefs)),
          split);
    }

    // Le voci che altrove sono pulsanti o barre del telefono: gli strumenti,
    // le schede aperte, Condividi e WhatsApp.
    final editorCommands = tab?.commands;
    if (hasDocument) {
      add(
        plain('menu-tools', Icons.build_outlined, pdfL10n(context).tbTools, () {
          if (editorCommands?.canOpenToolSheet ?? false) {
            editorCommands?.openToolSheet();
          } else {
            AppLog.instance.info('Strumenti',
                'Il foglio strumenti non serve: la barra e\' gia\' visibile');
            _toast('Gli strumenti sono già nella barra, su questo schermo.');
          }
        }),
        'tools',
      );
    }
    if (_tabs.isNotEmpty) {
      add(
        plain('menu-tabs', Icons.tab_outlined,
            '${l.editorOpenTabs} (${_tabs.length})', _showTabsSheet),
        'view',
        section: 'Schede',
      );
    }
    // Le voci che stanno anche nelle barre veloci del documento (la lente, il
    // cambio barra) e la Home: il menu le ha tutte.
    add(
      plain('menu-home', Icons.home_outlined, 'Home (recenti e preferiti)',
          () => unawaited(_openHome())),
      'file',
      section: 'Aprire',
    );
    if (hasDocument) {
      add(
        plain('menu-search', Icons.search, 'Cerca nel documento',
            () => pdfSearchRequest.value++),
        'view',
        section: 'Ricerca',
      );
      // Filtro delle pagine: solo a schermo, per il visore e le miniature.
      if (session != null) {
        add(
          AppCommand(
            id: 'menu-page-filter',
            label: 'Filtra pagine…',
            icon: Icons.filter_alt_outlined,
            source: l.paletteSourceMenu,
            searchTerms: const [
              'filtro',
              'filtra',
              'pagine',
              'nascondi',
              'mostra',
              'pari',
              'dispari',
              'annotazioni',
              'note',
              'vuote'
            ],
            run: () => unawaited(showPdfPageFilterDialog(
              context,
              session,
              searchPages: _searchHitPages(tab),
              searchQuery: tab?.viewer?.query ?? '',
            )),
          ),
          'view',
          section: 'Pagine',
        );
        // Una ricerca fatta: si vedono solo le pagine dove la parola c'e'.
        add(
          AppCommand(
            id: 'menu-page-filter-search',
            label: 'Mostra solo le pagine trovate dalla ricerca',
            icon: Icons.manage_search,
            source: l.paletteSourceMenu,
            searchTerms: const [
              'filtro',
              'filtra',
              'ricerca',
              'cerca',
              'trovate',
              'parola',
              'pagine',
              'mostra'
            ],
            run: () {
              final pages = _searchHitPages(tab);
              if (pages.isEmpty) {
                _toast('Nessuna pagina trovata: cerca prima una parola.');
                return;
              }
              final count = session.document.pageCount;
              session.setHiddenPages({
                for (var i = 0; i < count; i++)
                  if (!pages.contains(i)) i,
              }, pageCount: count);
              _toast('Si vedono le ${pages.length} pagine trovate. '
                  'Togli il filtro da "Filtra pagine…".');
            },
          ),
          'view',
          section: 'Pagine',
        );
      }
      // I livelli del PDF: si mostrano o si nascondono, e la stampa e la copia
      // del testo prendono solo quelli mostrati.
      if (session != null && !_readOnly && session.layers.isNotEmpty) {
        add(
          AppCommand(
            id: 'menu-layers',
            label: 'Livelli…',
            icon: Icons.layers_outlined,
            source: l.paletteSourceMenu,
            searchTerms: const [
              'layer',
              'strati',
              'visibilita',
              'mostra',
              'nascondi'
            ],
            run: () => unawaited(showPdfLayersDialog(context, session)),
          ),
          'view',
          section: 'Livelli',
        );
      }
      add(
        AppCommand(
          id: 'menu-tesone-bar',
          label: 'Barra del documento stile tesone',
          icon: Icons.swap_horiz,
          source: l.paletteSourceMenu,
          selected: TesoneBarSetting.instance.value,
          run: () => unawaited(
              TesoneBarSetting.instance.save(!TesoneBarSetting.instance.value)),
        ),
        'view',
        section: 'Barre',
        toggle: true,
      );
    }
    // Area di Modifica PDF: si sceglie un rettangolo sulla pagina e lo si
    // sposta o ingrandisce; con il secondo interruttore il contenuto segue.
    final areaSession = tab?.session;
    if (hasDocument && areaSession != null) {
      add(
        AppCommand(
          id: 'menu-content-area',
          label: 'Selezione area (Modifica PDF)',
          icon: Icons.crop_free,
          source: l.paletteSourceMenu,
          selected: areaSession.contentAreaMode,
          run: () => areaSession.contentAreaMode = !areaSession.contentAreaMode,
        ),
        'tools',
        section: 'Area di Modifica PDF',
        toggle: true,
      );
      add(
        AppCommand(
          id: 'menu-content-area-scales',
          label: 'Ridimensiona anche il contenuto',
          icon: Icons.zoom_out_map,
          source: l.paletteSourceMenu,
          selected: areaSession.contentAreaScales,
          run: () =>
              areaSession.contentAreaScales = !areaSession.contentAreaScales,
        ),
        'tools',
        section: 'Area di Modifica PDF',
        toggle: true,
      );
    }
    if (hasDocument && tab != null) {
      add(
        plain(
            'menu-share',
            Icons.share_outlined,
            WidgetsLocalizations.of(context).shareButtonLabel,
            () => unawaited(_shareDocument(tab))),
        'share',
        section: 'Inviare',
      );
      add(
        plain(
            'menu-whatsapp-contact',
            Icons.person_outline,
            'WhatsApp: contatto salvato',
            () => unawaited(_sendWhatsapp(tab, chooseSaved: true))),
        'share',
        section: 'Inviare',
      );
      add(
        plain(
            'menu-whatsapp',
            Icons.send_outlined,
            'WhatsApp: scelgo il contatto',
            () => unawaited(_sendWhatsapp(tab, chooseSaved: false))),
        'share',
        section: 'Inviare',
      );
    }

    // Importare una foto scegliendo subito la misura (la stessa scelta e'
    // poi sempre disponibile con "Misura della foto").
    const importSection = 'Importa foto con misura';
    for (final (id, icon, label, size) in <(String, IconData, String, String?)>[
      (
        'import-auto',
        Icons.auto_awesome_outlined,
        'Automatica (riconosce la misura)',
        null
      ),
      (
        'import-cards',
        Icons.badge_outlined,
        'Carte: identita\', credito, tessera sanitaria, patente',
        'card_cie'
      ),
      (
        'import-passport',
        Icons.menu_book_outlined,
        'Passaporto',
        'passport_id3'
      ),
      ('import-photoid', Icons.face_outlined, 'Foto tessera', 'photo_id_it'),
      ('import-a4', Icons.description_outlined, 'Foglio A4', 'a4'),
    ]) {
      add(
        plain('menu-$id', icon, label,
            () => unawaited(_importPhoto(sizeId: size))),
        'create',
        section: importSection,
      );
    }
    add(
      plain('menu-import-other', Icons.straighten_outlined, 'Altra misura...',
          () => unawaited(_importPhotoOtherSize())),
      'create',
      section: importSection,
    );

    // The editor's own command catalog - its tools (in dock order), panels
    // and view options, with their real names, icons and shortcuts. A tool or
    // panel added to the editor joins the palette with nothing to keep in step
    // here, and a tool armed from here runs the same prerequisites as the
    // toolbar (a measure tool asks for its scale first).
    if (editorCommands != null) {
      // the window's view mode, which the open editor binds too; set here so
      // a read-only tab (no editor mounted) still offers the view modes
      editorCommands.viewMode = _viewMode;
      for (final command in editorCommands.catalog(context)) {
        // the menu's own Save / Save As rows already cover these
        if (command.category == PdfCommandCategory.document) continue;
        final tool = command.category == PdfCommandCategory.tool;
        final blocked = tool && _readOnly;
        final appCommand = AppCommand(
          id: command.id,
          label: command.label(context),
          icon: command.icon,
          source: switch (command.category) {
            PdfCommandCategory.tool => l.paletteSourceTool(
                command.toolGroup?.label(context) ?? l.paletteSourceMenu),
            PdfCommandCategory.panel => l.paletteSourcePanel,
            PdfCommandCategory.view => l.paletteSourceView,
            _ => l.paletteSourceMenu,
          },
          shortcut: command.shortcutLabel,
          enabled: command.enabled.value && !blocked,
          disabledReason: blocked ? l.editorMenuReadOnly : null,
          selected: command.selected.value,
          searchTerms: switch (command.id) {
            'tool-freeText' => const [
                'add text',
                'ajouter du texte',
                'テキストを追加',
                'إضافة نص',
              ],
            'tool-signature' => const [
                'sign',
                'signer',
                '手書き署名',
                'توقيع',
              ],
            _ => const [],
          },
          run: () => unawaited(command.invoke(context)),
        );
        switch (command.category) {
          case PdfCommandCategory.tool:
            // Gli strumenti del gruppo Pagine sono le stesse voci della
            // macroarea Pagine: nel menu si mostrano una volta sola.
            add(
              appCommand,
              command.id.startsWith('pages-') ? 'pages' : 'tools',
              section: command.toolGroup?.label(context),
            );
          case PdfCommandCategory.panel:
            add(appCommand, 'view', section: 'Pannelli', toggle: true);
          case PdfCommandCategory.view:
            // colore pagina, autore e scorciatoie aprono una finestra: non
            // sono interruttori
            final dialog = const {
              'view-page-color',
              'view-author',
              'view-shortcuts',
            }.contains(command.id);
            add(
              appCommand,
              'view',
              section:
                  dialog ? 'Aspetto e personalizzazione' : 'Opzioni di vista',
              toggle: !dialog,
            );
          default:
            add(appCommand, 'tools', section: 'Altro');
        }
      }
    } else {
      // Nothing open: the tools still list, dimmed, so the palette answers
      // "where is it?" before a document is.
      for (final (:group, :entry) in pdfToolCatalog()) {
        final tool = entry.tool;
        add(
          AppCommand(
            id: tool != null
                ? 'tool-${tool.name}'
                : 'markup-${entry.markup!.name}',
            label: entry.label(context),
            icon: entry.icon,
            source: l.paletteSourceTool(group.label(context)),
            shortcut: tool == null ? null : pdfEditToolShortcutLabel(tool),
            enabled: false,
            disabledReason: l.paletteNeedsDocument,
            searchTerms: switch (tool) {
              PdfEditTool.freeText => const [
                  'add text',
                  'ajouter du texte',
                  'テキストを追加',
                  'إضافة نص',
                ],
              PdfEditTool.signature => const [
                  'sign',
                  'signer',
                  '手書き署名',
                  'توقيع',
                ],
              _ => const [],
            },
            run: () {},
          ),
          'tools',
          section: group.label(context),
        );
      }
    }

    // I file recenti, con "Mostra tutti" e "Svuota l'elenco".
    const recentSection = 'Recenti';
    final recents = _recentMenuEntries();
    for (final entry in recents) {
      add(
        AppCommand(
          id: 'recent-${entry.id}',
          label: entry.title.isEmpty ? l.editorUntitled : entry.title,
          icon: Icons.picture_as_pdf_outlined,
          source: l.paletteSourceFile,
          subtitle: _recentOpenedLabel(entry),
          run: () => unawaited(_openRecent(entry)),
        ),
        'file',
        section: recentSection,
      );
    }
    add(
      AppCommand(
        id: 'view-all-recent-files',
        label: l.editorViewAllRecentFiles,
        icon: Icons.grid_view_outlined,
        source: l.paletteSourceFile,
        enabled: _availableRecentEntries().isNotEmpty,
        // Il browser si apre al fotogramma dopo, a menu chiuso.
        run: () => WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _showRecentFiles();
        }),
      ),
      'file',
      section: recentSection,
    );
    // Sempre presente (spenta e nascosta se l'elenco e' vuoto): cosi' il
    // compositore ha le stesse voci su ogni dispositivo.
    add(
      AppCommand(
        id: 'menu-clear-recent-files',
        label: l.editorClearRecentFiles,
        icon: Icons.clear_all,
        source: l.paletteSourceMenu,
        enabled: recents.isNotEmpty,
        disabledReason: recents.isEmpty ? 'Nessun file recente' : null,
        run: () => unawaited(_recents.clear()),
      ),
      'file',
      section: recentSection,
    );

    return _applyMenuLayout(entries);
  }

  Future<void> _openCommandPalette() async {
    if (_paletteOpen) return;
    _paletteOpen = true;
    try {
      await showCommandPalette(context, commands: _paletteCommands());
    } finally {
      _paletteOpen = false;
    }
  }

  /// Shows/hides the developer tools panel (F12; every build mode unless
  /// stripped with --dart-define=DEVTOOLS=false).
  void _toggleDevTools() {
    if (!kDevToolsEnabled) return;
    setState(() => _devToolsOpen.value = !_devToolsOpen.value);
  }

  /// Global F12 hook (registered in initState): a devtools toggle must work
  /// regardless of where focus sits - a CallbackShortcuts binding goes deaf
  /// whenever the focused node leaves its subtree (e.g. after the panel
  /// itself opens).
  bool _onGlobalKeyEvent(KeyEvent event) {
    if (kDevToolsEnabled &&
        event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.f12) {
      _toggleDevTools();
      return true;
    }
    // ⌘K / Ctrl+K reaches the command palette from anywhere, for the same
    // reason F12 does: a global surface that only answers while some
    // particular widget holds focus is a surface you cannot rely on. With
    // nothing open yet - the welcome screen, no focused viewer - it is the
    // one way in besides the menu.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyK &&
        (HardwareKeyboard.instance.isMetaPressed ||
            HardwareKeyboard.instance.isControlPressed)) {
      unawaited(_openCommandPalette());
      return true;
    }
    return false;
  }

  // --- build ---------------------------------------------------------------

  Widget _buildFileDropTarget(Widget child) {
    void dragDone(DropDoneDetails detail) {
      setState(() {
        _dragging = false;
        _draggingOverThumbnails = false;
      });
      unawaited(_onFilesDropped(detail));
    }

    final handle = _nativeWindowHandle;
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.macOS) &&
        handle != null) {
      return NativeWindowDropTarget(
        windowHandle: handle,
        onDragEntered: (detail) => _onDragMoved(detail.globalPosition),
        onDragUpdated: (detail) => _onDragMoved(detail.globalPosition),
        onDragExited: (_) => _onDragEnded(),
        onDragDone: dragDone,
        child: child,
      );
    }
    return DropTarget(
      onDragEntered: (detail) => _onDragMoved(detail.globalPosition),
      onDragUpdated: (detail) => _onDragMoved(detail.globalPosition),
      onDragExited: (_) => _onDragEnded(),
      onDragDone: dragDone,
      child: child,
    );
  }

  /// The app's header bar: the app menu, the tabs and the app's actions.
  /// Over an open document the editor or reader draws it ([PdfEditorView.
  /// headerBuilder], [PdfReader.headerBuilder]; [parts] set), with the
  /// shell's own controls as its second row - one header, not an app bar
  /// stacked over the shell's.
  ///
  /// [content] is the app's own part of the bar, built once per
  /// EditorScreen build: the editor rebuilds its header on every preference
  /// or session tick, and reusing these widget instances lets those rebuilds
  /// skip the app menu, the tab strip and the app actions.
  PreferredSizeWidget _buildAppBar(DocumentTab? tab,
      {PdfHeaderParts? parts, _AppBarContent? content}) {
    if (_tesoneOn(tab)) return _buildTesoneAppBar(tab!, parts: parts);
    final app = content ?? _appBarContent(tab);
    final phone = _usesAppMenuSheet(context);
    // phone: the selected tool and a folding search sit in the second row
    final searchPart = parts?.searchToggle ?? parts?.search;
    final toolCommands = tab?.commands;
    final toolPart = toolCommands == null || tab?.session == null
        ? null
        : ListenableBuilder(
            listenable: Listenable.merge([toolCommands, tab!.session!]),
            builder: (context, _) {
              final build = toolCommands.currentToolBuilder;
              if (build == null) return const SizedBox.shrink();
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: phone ? 2 : 4),
                // phone: the tool is always just its icon (no label, no
                // chevron), see _currentToolSurface
                child: ValueListenableBuilder<bool>(
                  valueListenable: pdfSearchOpen,
                  builder: (context, searching, _) =>
                      SizedBox(width: phone ? 52 : 150, child: build(context)),
                ),
              );
            },
          );
    // phone: undo/redo sit in the header's single row, after the tool
    final session = tab?.session;
    final undoRedo = session == null
        ? null
        : ListenableBuilder(
            listenable: session,
            builder: (context, _) =>
                Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(
                key: const ValueKey('pdf-undo'),
                icon: const Icon(Icons.undo),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 36),
                onPressed: session.canUndo ? session.undo : null,
              ),
              IconButton(
                key: const ValueKey('pdf-redo'),
                icon: const Icon(Icons.redo),
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 36),
                onPressed: session.canRedo ? session.redo : null,
              ),
            ]),
          );
    // Cambia barra: dalla barra normale a quella stile tesone (stessa scelta
    // delle Impostazioni, salvata sul dispositivo).
    final tesoneSwitch = tab?.session == null
        ? null
        : IconButton(
            key: const ValueKey('tesone-switch-on'),
            tooltip: 'Cambia barra: stile tesone',
            icon: const Icon(Icons.swap_horiz),
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            onPressed: () => unawaited(TesoneBarSetting.instance.save(true)),
          );
    final editorRow = parts == null
        ? null
        : parts.compact
            ? parts.bar(
                color: Colors.transparent,
                leading: [
                  // il numero di pagina sta nella pastiglia sotto la barra
                  if (toolPart != null) toolPart,
                  if (phone && undoRedo != null) undoRedo,
                  if (searchPart != null) searchPart,
                ],
                trailing: [
                  if (tesoneSwitch != null) tesoneSwitch,
                  if (parts.controls(includeSave: false) case final more?) more,
                ],
              )
            : parts.bar(
                color: Colors.transparent,
                leading: [
                  if (parts.pageNumber case final pageNumber?) pageNumber,
                  if (parts.zoom case final zoom?) zoom,
                  if (parts.search case final search?) search,
                ],
                trailing: [
                  if (tesoneSwitch != null) tesoneSwitch,
                  if (parts.viewOptions case final viewOptions?) viewOptions,
                  if (parts.panelSwitch case final panels?) panels,
                  if (parts.save case final save?) save,
                ],
              );
    // the compact bar's save/share button stays live without edits (sharing
    // an unedited file is the phone's main action); ⌘S still saves only when
    // there is something to save
    final save = parts != null && parts.compact && !phone
        ? parts.saveButton(enabledWhenUnchanged: true)
        : null;
    // la ricerca ha una riga sua, sotto la barra
    final searchRow = parts != null && parts.compact && pdfSearchOpen.value
        ? parts.searchRow
        : null;
    final underRows = <Widget>[
      if (editorRow != null && !phone) SizedBox(height: 48, child: editorRow),
      if (searchRow != null) SizedBox(height: 52, child: searchRow),
    ];
    return AppBar(
      key: const ValueKey('editor-app-bar'),
      leading: app.leading,
      leadingWidth: phone ? 48 : _appMenuLeadingWidth,
      centerTitle: false,
      // phone: one single row - menu, page, tool, undo/redo, search, close
      title: phone ? editorRow : app.title,
      titleSpacing: phone ? 0 : (_tabs.isEmpty ? null : 8),
      actions: [
        ...app.actions,
        if (save != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: save,
          ),
      ],
      bottom: underRows.isEmpty
          ? null
          : PreferredSize(
              preferredSize: Size.fromHeight((editorRow != null && !phone ? 48 : 0) +
                  (searchRow != null ? 52 : 0)),
              child: Column(children: underRows),
            ),
    );
  }

  _AppBarContent _appBarContent(DocumentTab? tab) => (
        leading: _buildAppMenu(tab),
        title: _usesAppMenuSheet(context)
            ? null
            : _tabs.isEmpty
                ? _buildEmptyTabsTitle()
                : _buildTabsTitle(),
        actions: _buildActions(tab),
      );

  /// Whether [_buildBody] shows [tab] in a [PdfEditorView] or, read-only, a
  /// [PdfReader] - whose header then carries the app bar.
  bool _shellDrawsAppBar(DocumentTab? tab) =>
      tab != null &&
      !tab.isDeferredPath &&
      !tab.isDeferred &&
      !tab.isLoading &&
      tab.error == null &&
      !tab.isComparison &&
      !tab.isPreview;

  @override
  Widget build(BuildContext context) {
    _rememberActive();
    final tab = _active;
    // Il tasto Salva sopra la casella di testo usa il salvataggio dell'app.
    if (tab != null) {
      tab.session?.onSaveRequested = () => unawaited(_save(tab));
    }
    return Scaffold(
      // La tastiera copre il documento senza spostarlo né ridimensionarlo.
      resizeToAvoidBottomInset: false,
      appBar: _shellDrawsAppBar(tab) ? null : _buildAppBar(tab),
      bottomNavigationBar: ListenableBuilder(
        listenable: Listenable.merge([
          BottomBarSetting.instance,
          BottomBarPeek.visible,
          TesoneBarSetting.instance,
          if (tab?.commands != null) tab!.commands!,
        ]),
        builder: (context, _) {
          // Documento aperto con la barra stile tesone: al posto di
          // Home/Crea/File/Strumenti/Impostazioni ci sono gli strumenti.
          if (_tesoneOn(tab)) {
            final session = tab!.session!;
            return RebuildOnChange(
              // anche la scelta del tap lungo: ridisegna solo la barra, non
              // tutta la schermata
              source: Listenable.merge([session, TesoneBarChoices.instance]),
              read: () => (
                session.tool,
                session.markupTool,
                TesoneBarChoices.instance.snapshot,
              ),
              builder: (_) {
                _keepViewportWithStyleStrip(tab, session);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TesoneStyleStrip(session: session),
                    _buildTesoneToolbar(tab),
                  ],
                );
              },
            );
          }
          return BottomBarSetting.instance.value || BottomBarPeek.visible.value
              ? AppBottomBar(onSelected: (item) => _onBottomBar(item, tab))
              : const SizedBox.shrink();
        },
      ),
      body: CallbackShortcuts(
        // ⌘P (macOS) / Ctrl+P (Windows, Linux, web) print the active document.
        // Placed above the editor so the SDK's own shortcuts take precedence;
        // an unhandled print key bubbles up to here.
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyP, meta: true):
              _printActive,
          const SingleActivator(LogicalKeyboardKey.keyP, control: true):
              _printActive,
          const SingleActivator(LogicalKeyboardKey.keyO, meta: true):
              _pickAndOpen,
          const SingleActivator(LogicalKeyboardKey.keyO, control: true):
              _pickAndOpen,
          const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
              _newDocument,
          const SingleActivator(LogicalKeyboardKey.keyN, control: true):
              _newDocument,
          if (widget.onNewWindow != null)
            const SingleActivator(LogicalKeyboardKey.keyN,
                meta: true, shift: true): _newWindow,
          if (widget.onNewWindow != null)
            const SingleActivator(LogicalKeyboardKey.keyN,
                control: true, shift: true): _newWindow,
          const SingleActivator(LogicalKeyboardKey.keyO,
              meta: true, shift: true): _openMostRecent,
          const SingleActivator(LogicalKeyboardKey.keyO,
              control: true, shift: true): _openMostRecent,
        },
        child: _buildFileDropTarget(Builder(builder: (context) {
          final compactDevTools = _isCompactWidth(context);
          // on a wide window an editable document docks the panel itself
          final appDevTools = _devToolsOpen.value &&
              kDevToolsEnabled &&
              !_devToolsInEditor(tab, compact: compactDevTools);
          return Stack(
            children: [
              // On wide screens the devtools panel docks beside the body
              // (like the editor's own sidebars), so the viewer relays out
              // narrower instead of being overlaid - zoom and scroll
              // gestures keep their space. On phones there is no room for a
              // side dock, so it rides up as a bottom sheet instead (below).
              Positioned.fill(
                child: Row(
                  children: [
                    Expanded(
                        child:
                            _withTesoneTitle(tab, _buildBodyWithDevTools(tab))),
                    if (appDevTools && !compactDevTools)
                      DevToolsPanel(
                        onClose: _toggleDevTools,
                        session: tab?.session,
                        viewerController: tab?.viewer,
                        documentTitle: tab?.title,
                      ),
                  ],
                ),
              ),
              // The full-window hint yields to the thumbnails' own
              // insertion marker once the drag is over a page panel - the
              // marker already says exactly where the pages will land.
              if (_dragging && !_draggingOverThumbnails)
                Positioned.fill(
                  child: _DropOverlay(
                    canInsert: tab?.session != null && !_readOnly,
                  ),
                ),
              // Phone devtools: a bottom sheet over the viewer. Scrim-less,
              // so the page underneath still takes gestures (matching the
              // docked panel, which never blocked the viewer either).
              if (appDevTools && compactDevTools)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    top: false,
                    child: DevToolsPanel(
                      onClose: _toggleDevTools,
                      session: tab?.session,
                      viewerController: tab?.viewer,
                      documentTitle: tab?.title,
                      bottomSheet: true,
                    ),
                  ),
                ),
            ],
          );
        })),
      ),
    );
  }

  /// Whether the developer tools dock inside the editor ([_devToolsPanel])
  /// rather than beside the body: over an editable document on a wide
  /// window.
  bool _devToolsInEditor(DocumentTab? tab, {required bool compact}) =>
      kDevToolsEnabled && !compact && _shellDrawsAppBar(tab) && !_readOnly;

  /// The developer tools as one of the editor's dock panels. F12 opens it
  /// (no panel switch toggle); the editor gives it its frame.
  PdfEditorPanel _devToolsPanel(DocumentTab tab) => PdfEditorPanel(
        id: 'devtools',
        icon: Icons.build_outlined,
        label: 'Developer tools',
        open: _devToolsOpen,
        showInPanelSwitch: false,
        width: 360,
        minWidth: 300,
        maxWidth: 560,
        builder: (context, geometry) => DevToolsPanel(
          onClose: _toggleDevTools,
          session: tab.session,
          viewerController: tab.viewer,
          documentTitle: tab.title,
          geometry: geometry,
        ),
      );

  /// Rebuild only the mounted document shell when its raster-cache policy
  /// changes. Listening to the full [AppDevTools] model here would also rebuild
  /// it for every captured log line and periodic panel refresh.
  Widget _buildBodyWithDevTools(DocumentTab? tab) {
    if (!kDevToolsEnabled) return _buildBody(tab);
    return ValueListenableBuilder<PdfPageRasterCachePolicy>(
      valueListenable: AppDevTools.instance.pageRasterCachePolicy,
      builder: (context, _, __) =>
          ValueListenableBuilder<PdfPageRasterWarmPolicy>(
        valueListenable: AppDevTools.instance.pageRasterWarmPolicy,
        builder: (context, _, __) =>
            ValueListenableBuilder<TileRasterBackendMode>(
          valueListenable: AppDevTools.instance.tileRasterBackendMode,
          builder: (context, _, __) => ValueListenableBuilder<int>(
            valueListenable: AppDevTools.instance.tileRasterBackendRevision,
            builder: (context, _, __) => _devToolsPointerLog(_buildBody(tab)),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(DocumentTab? tab) {
    final pageRasterCachePolicy =
        AppDevTools.instance.pageRasterCachePolicy.value;
    final pageRasterWarmPolicy =
        AppDevTools.instance.pageRasterWarmPolicy.value;
    final tileRasterBackend = AppDevTools.instance.tileRasterBackend;
    if (tab == null) {
      final welcome = WelcomeScreen(
        recents: _recents,
        onOpen: _pickAndOpen,
        onNewDocument: () => unawaited(_newDocument()),
        onOpenRecent: _openRecent,
        onOpenRecentInNewWindow: _openRecentInNewWindow,
        // Recents can load before the session list. Starting their first-page
        // renders during that transient welcome frame wastes enough platform-
        // thread work to beachball macOS, only for restore to replace the
        // welcome screen immediately. Enable them once restore has decided
        // that there really is no document to show.
        thumbnails: _sessionLoaded ? _recentThumbnails : null,
      );
      // Con "Home come schermata iniziale" acceso si vede la Home; il
      // benvenuto resta finche' non si e' deciso che non c'e' nessun documento.
      // All'avvio resta invisibile (niente lampo di "Apri file" prima del
      // documento) ma c'e' gia'.
      return Opacity(
        opacity: _startupPending > 0 ? 0 : 1,
        child: ValueListenableBuilder<bool>(
          valueListenable: StartHomeSetting.instance,
          builder: (context, home, _) =>
              home && _sessionLoaded ? _homeScreen(embedded: true) : welcome,
        ),
      );
    }
    if (tab.isDeferredPath) {
      // First time we show a restored path-only tab: open it progressively
      // (after this frame), showing the placeholder meanwhile. Held off while
      // the session is still restoring, so only the finally-active tab opens.
      if (!_restoringSession) _materializeDeferredPath(tab);
      return _startupPending > 0
          ? const SizedBox.expand()
          : _OpeningDocument(title: tab.title);
    }
    if (tab.isDeferred) {
      // First time we show a deferred tab: parse it (after this frame) and
      // show the same placeholder a fresh open uses meanwhile.
      _materializeDeferred(tab);
      return _startupPending > 0
          ? const SizedBox.expand()
          : _OpeningDocument(title: tab.title);
    }
    if (tab.isLoading) {
      return _startupPending > 0
          ? const SizedBox.expand()
          : _OpeningDocument(title: tab.title);
    }
    if (tab.error != null) {
      return _OpenErrorDocument(
        message: tab.error!,
        onOpen: _pickAndOpen,
      );
    }
    if (tab.isComparison) {
      return PdfComparisonView(
        key: ValueKey(tab),
        before: tab.compareBefore!,
        after: tab.compareAfter!,
        pageRasterCachePolicy: pageRasterCachePolicy,
        pageRasterWarmPolicy: pageRasterWarmPolicy,
        tileRasterBackend: tileRasterBackend,
      );
    }
    if (tab.isPreview) {
      // A progressive first paint: render the read-only sparse document while
      // the complete bytes stream in, with a slim progress bar for that read.
      return _ProgressivePreview(
        key: ValueKey(tab),
        tab: tab,
        preferences: _prefs,
        viewMode: _viewMode,
        onAction: _onAction,
        pageRasterCachePolicy: pageRasterCachePolicy,
        pageRasterWarmPolicy: pageRasterWarmPolicy,
        tileRasterBackend: tileRasterBackend,
      );
    }
    _maybeAutoOcr(tab);
    _maybeSuggestLineArt(tab);
    // built once per EditorScreen build (see _buildAppBar)
    final appBar = _appBarContent(tab);
    // one header: the app bar, drawn by the shell with its own controls as
    // the second row (see _buildAppBar)
    Widget header(BuildContext context, PdfHeaderParts parts) {
      final bar = _buildAppBar(tab, parts: parts, content: appBar);
      // the height a Scaffold gives its app bar: the bar plus the status
      // bar inset it pads itself by
      return SizedBox(
        height: bar.preferredSize.height + MediaQuery.paddingOf(context).top,
        child: bar,
      );
    }

    if (_readOnly) {
      return PdfReader(
        key: ValueKey(tab),
        headerBuilder: header,
        bytes: tab.session!.bytes,
        documentId: tab.documentId,
        controller: tab.viewer,
        preferences: _prefs,
        viewMode: _viewMode,
        onAction: _onAction,
        // View mode is for reading the document as it is: the paper colour is
        // an authoring choice, so the View options menu drops "Page color…"
        // here and keeps it in edit mode.
        features: PdfReaderFeatures(
          // in lettura i campi dei moduli non si compilano
          fillForms: !widget.openReadOnly,
          pageColorEditable: false,
          pagePill: true,
          // barre sempre visibili: niente visione a tutto schermo da sola
          autoHideChrome: false,
        ),
        pageRasterCachePolicy: pageRasterCachePolicy,
        pageRasterWarmPolicy: pageRasterWarmPolicy,
        tileRasterBackend: tileRasterBackend,
      );
    }
    return PdfEditorView(
      key: ValueKey(tab),
      // Stessa soglia "telefono" dell'app: la barra strumenti e i pannelli
      // passano al layout compatto alla stessa larghezza dell'intestazione.
      theme: const PdfEditorThemeData(compactWidth: _appCompactWidth),
      // The header with the page number stays on screen while reading: it is
      // not hidden by scrolling on a phone.
      features: PdfEditorFeatures(
        undoRedo: !_usesAppMenuSheet(context),
        autoHideChrome: false,
        // il numero di pagina sta nella pastiglia sotto la barra, uguale su
        // tutte le piattaforme
        pagePill: true,
      ),
      toolGroups: [...pdfToolGroups, _pagesToolGroup(tab)],
      documentId: tab.documentId,
      controller: tab.session,
      viewerController: tab.viewer,
      commands: tab.commands,
      viewMode: _viewMode,
      pageRasterCachePolicy: pageRasterCachePolicy,
      pageRasterWarmPolicy: pageRasterWarmPolicy,
      tileRasterBackend: tileRasterBackend,
      onSave: (_) => unawaited(_save(tab)),
      onSaveAs: (_) => unawaited(_save(tab, saveAs: true)),
      headerBuilder: header,
      // F12's developer tools dock with the editor's own panels - resizable,
      // and movable to any edge (a phone keeps the app's own bottom sheet)
      extraPanels: [
        if (_devToolsInEditor(tab, compact: _isCompactWidth(context)))
          _devToolsPanel(tab),
      ],
      saveButtonIcon: _usesMobileShare ? Icons.share_outlined : Icons.save_alt,
      saveButtonLabel: _usesMobileShare
          ? WidgetsLocalizations.of(context).shareButtonLabel
          : null,
      // The shell enables Save off its *own* session history, which misses two
      // cases the app knows about. A brand-new untitled document has no on-disk
      // origin yet, so Save (button + Ctrl/⌘+S) stays live even before the
      // first edit - the first save writes the file via the Save As flow. And a
      // crash-recovered document opens at the revision it was lost on, so the
      // session sees no edits of its own while the app knows the file on disk
      // is still behind - without this the user could not save the very work we
      // just handed back.
      // (On a compact layout the save/share button in the app bar stays live
      // regardless - see _buildAppBar - but ⌘S does not.)
      alwaysAllowSave: tab.isUnsaved || tab.isDirty,
      onPickPdfToInsert: () => pickPdfBytes(appL10n(context).fileTypePdf),
      // the strip's "Insert PDF…" opens the multi-document insert dialog
      onPickPdfFilesToInsert: _pickInsertFiles,
      // a PDF dragged in from the desktop can be dropped between two page
      // thumbnails; the drop lands its pages exactly there
      thumbnailDropController: _thumbnailDrop,
      onExportPages: (bytes) => unawaited(_exportPages(tab, bytes)),
      onAction: _onAction,
      annotationMenuBuilder: _annotationMenuActions,
      onReadAloud: (text) => unawaited(_readAloud(text)),
      readAloudLabel: _readAloudTexts().read,
      formImagePicker: (context, field) => pickImageBytesFromSource(context),
      imagePicker: pickImageBytesFromSource,
      systemPdfPasteProvider: (context) =>
          (widget.pdfClipboardReader ?? readPdfFromClipboard)(),
      systemImagePasteProvider: (context) =>
          (widget.imageClipboardReader ?? readImageFromClipboard)(),
      systemImagePasteOverridesLocalClipboard: imageClipboardTracksOwnership,
      systemTextPasteProvider: (context) =>
          (widget.textClipboardReader ?? readTextFromClipboard)(),
      onPasteNothing: () => _toast(
          'Negli appunti non c\'è niente da incollare. Copia una foto o uno '
          'screenshot, oppure usa «Immagine dalla galleria».'),
      onExportSelectedContentImage: (context, image) =>
          _exportSelectedContentImage(context, tab, image),
      onExportCustomStamps: _exportCustomStamps,
      onImportCustomStamps: _importCustomStamps,
      // The Snapshot tool keeps a vector copy on the in-app clipboard for
      // paste-back; desktop also offers PDF and PNG on the system clipboard.
      onSnapshot: clipboardSnapshotHandler(
        writer: widget.imageClipboardWriter,
        snapshotWriter: widget.snapshotClipboardWriter,
        onResult: (copied) {
          if (!mounted) return;
          _toast(copied
              ? appL10n(context).editorSnapshotCopied
              : appL10n(context).editorSnapshotCopyFailed);
        },
      ),
      // The signature-box tool: drag a box, then pick an identity and
      // appearance and cryptographically sign into that rectangle.
      onPlaceSignature: (context, {required pageIndex, required pageRect}) =>
          _digitallySign(tab, placement: (page: pageIndex, rect: pageRect)),
    );
  }

  /// The app's own app bar actions (the editor's save joins them on compact
  /// layouts - see [_buildAppBar]).
  List<Widget> _buildActions(DocumentTab? tab) {
    final compact = _isCompactWidth(context);
    return [
      // Background OCR progress (when a job is running) - non-blocking, so the
      // user keeps using the PDF while hundreds of pages are recognized.
      ValueListenableBuilder<OcrJobStatus?>(
        valueListenable: _ocr.status,
        builder: (context, status, _) => status == null
            ? const SizedBox.shrink()
            : OcrStatusChip(
                    status: status,
                    fast: FastOcr.selected,
                    onCancel: _onOcrCancel),
      ),
      if (_reading(tab))
        IconButton(
          key: const ValueKey('start-editing'),
          icon: const Icon(Icons.edit),
          tooltip: 'Modifica',
          onPressed: () => setState(() {
            tab!.readMode = false;
            _readOnlyChoice = false;
          }),
        ),
      if (_showsSelectionCopyAction && tab?.viewer != null)
        ListenableBuilder(
          listenable: tab!.viewer!,
          builder: (context, _) => !tab.viewer!.hasSelection
              ? const SizedBox.shrink()
              : IconButton(
                  key: const ValueKey('selection-copy-action'),
                  icon: const Icon(Icons.copy),
                  tooltip: appL10n(context).editorCopySelectedTextTooltip,
                  onPressed: () async {
                    await tab.viewer!.copySelection();
                    if (!context.mounted) return;
                    _toast(appL10n(context).editorCopiedToClipboard);
                  },
                ),
        ),
      // telefono: le schede aperte si aprono dal menu, non da un pulsante
    ];
  }

  /// True dove l'intestazione e' quella del telefono (finestra stretta su
  /// Android e iOS): senza titolo, che sta in cima al menu. Il menu in
  /// se' e' lo stesso dappertutto (vedi [_buildAppMenu]); il nome viene dal
  /// vecchio foglio del telefono, che non c'e' piu'.
  bool _usesAppMenuSheet(BuildContext context) =>
      !_usesCompactAppMenu && _isCompactWidth(context);

  /// Il menu dell'app e' uno solo, uguale su telefono, PC, web e Mac: una
  /// finestra con la ricerca in cima e le voci in macroaree a fisarmonica
  /// (vedi app_menu.dart). Le voci sono quelle del campo "Cerca".
  Widget _buildAppMenu(DocumentTab? tab) => IconButton(
        key: const ValueKey('dartpdf-app-menu'),
        iconSize: _appMenuIconSize,
        icon: const Icon(Icons.menu, semanticLabel: 'DartPDF'),
        tooltip: appL10n(context).editorAppMenuTooltip,
        onPressed: () {
          BottomBarPeek.onMenuButton();
          unawaited(_showAppMenu(tab));
        },
      );

  /// Le macroaree del menu, nell'ordine in cui compaiono.
  /// La disposizione del menu (assets/menu_layout.json): dove sta ogni voce.
  /// Vuota finche' il file non si e' letto, e se il file non dice niente vale
  /// quella del codice.
  static MenuLayout _menuLayout = MenuLayout.empty;

  /// Le macroarea nell'ordine del file; quelle che il file non nomina seguono
  /// nell'ordine del codice.
  static List<(String, String, IconData)> _orderedMenuAreas() {
    final order = _menuLayout.areaOrder;
    final all = _allMenuAreas();
    if (order.isEmpty) return all;
    int rank(String id) {
      final i = order.indexOf(id);
      return i < 0 ? order.length + all.indexWhere((a) => a.$1 == id) : i;
    }

    return [...all]..sort((a, b) => rank(a.$1).compareTo(rank(b.$1)));
  }

  /// Le macroaree che esistono adesso: quelle del codice senza le eliminate,
  /// piu' quelle create da chi compone il menu (nome e icona dal file).
  static List<(String, String, IconData)> _allMenuAreas() => [
        for (final a in _menuAreas)
          if (!_menuLayout.isAreaDeleted(a.$1)) a,
        for (final c in _menuLayout.customAreas)
          (c.id, c.title, kMenuAreaIcons[c.icon] ?? Icons.folder_outlined),
      ];

  /// Il titolo di una macroarea (del codice o creata), null se non esiste.
  static String? _areaTitleOf(String id) {
    for (final (areaId, title, _) in _allMenuAreas()) {
      if (areaId == id) return title;
    }
    return null;
  }

  /// L'ordine dei blocchi di una macroarea: quello del file se lo dice, altrimenti
  /// quello del codice.
  static List<String?> _sectionOrderOf(String area) =>
      _menuLayout.sectionOrder(area) ??
      _menuSectionOrder[area] ??
      const <String?>[];

  /// Il posto di una voce nel file. I file recenti non sono nel file (sono di
  /// ogni dispositivo): stanno dove sta "Mostra tutti".
  static MenuPlace? _layoutPlaceOf(MenuLayout layout, String id) =>
      layout.placeOf(id) ??
      (id.startsWith('recent-')
          ? layout.placeOf('view-all-recent-files')
          : null);

  /// Applica il file di disposizione alle voci: una voce che il file nomina va
  /// nella sua macroarea e nel suo blocco, nell'ordine scritto; le altre
  /// restano dove le ha messe il codice, dopo quelle del file. Cambia anche il
  /// percorso mostrato nella ricerca.
  List<_MenuEntry> _applyMenuLayout(List<_MenuEntry> entries) {
    final layout = _menuLayout;
    if (layout.isEmpty) return entries;
    final placed = <_MenuEntry>[];
    for (final entry in entries) {
      final place = _layoutPlaceOf(layout, entry.command.id);
      var area = entry.area;
      var section = entry.section;
      var changed = false;
      if (place != null &&
          !layout.isAreaDeleted(place.area) &&
          _areaTitleOf(place.area) != null) {
        area = place.area;
        section = place.section;
        changed = true;
      }
      // Una macroarea eliminata non ha piu' voci: le funzioni che il codice
      // ci metteva vanno in "Altre voci".
      if (layout.isAreaDeleted(area)) {
        area = 'other';
        section = null;
        changed = true;
      }
      final areaTitle = changed ? _areaTitleOf(area) : null;
      if (!changed || areaTitle == null) {
        placed.add(entry);
        continue;
      }
      final c = entry.command;
      placed.add((
        command: AppCommand(
          id: c.id,
          label: c.label,
          icon: c.icon,
          source: c.source,
          run: c.run,
          shortcut: c.shortcut,
          subtitle: c.subtitle,
          enabled: c.enabled,
          disabledReason: c.disabledReason,
          selected: c.selected,
          searchTerms: c.searchTerms,
          path: [
            areaTitle,
            if (section != null && section.isNotEmpty) section,
            c.label,
          ],
        ),
        area: area,
        section: section,
        toggle: entry.toggle,
      ));
    }
    final indexed = [for (var i = 0; i < placed.length; i++) (i, placed[i])];
    int rankOf((int, _MenuEntry) e) {
      final id = e.$2.command.id;
      final place = _layoutPlaceOf(layout, id);
      if (place == null) return (1 << 30) + e.$1;
      // I file recenti stanno subito prima di "Mostra tutti", nell'ordine di
      // prima; le altre voci hanno il posto scritto nel file.
      return id.startsWith('recent-')
          ? place.rank * 100000 + (e.$1 % 40000)
          : place.rank * 100000 + 50000;
    }

    indexed.sort((a, b) => rankOf(a).compareTo(rankOf(b)));
    return [for (final e in indexed) e.$2];
  }

  /// Chiede il token GitHub per scrivere in note1977/note. [problem] e' il
  /// motivo per cui lo richiede di nuovo, se il precedente e' stato rifiutato.
  Future<String?> _askUploadToken({String? problem}) async {
    final controller = TextEditingController();
    final token = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Token GitHub'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (problem != null) ...[
              Text(problem),
              const SizedBox(height: 12),
            ],
            const Text('Incolla il token del repo delle note (note1977/note).'),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'ghp_…'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Annulla'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Invia'),
          ),
        ],
      ),
    );
    final value = token?.trim();
    return value == null || value.isEmpty ? null : value;
  }

  /// Le voci del menu di adesso, nel formato del compositore: macroarea per
  /// macroarea e blocco per blocco, nell'ordine in cui il menu le mostra. Si
  /// ricostruiscono ogni volta dal menu vero, quindi una funzione nuova compare
  /// da sola, segnata "nuova" finche' non si salva.
  List<MenuComposerArea> _composerAreas() {
    final entries = _commandEntries();
    final layout = _menuLayout;
    final custom = {for (final c in layout.customAreas) c.id: c};
    return [
      for (final (id, title, _) in _orderedMenuAreas())
        () {
          final bySection = <String?, List<_MenuEntry>>{};
          for (final e in entries) {
            // I file recenti sono di ogni dispositivo: non fanno parte della
            // disposizione, che deve essere la stessa ovunque.
            if (e.area == id && !e.command.id.startsWith('recent-')) {
              (bySection[e.section] ??= []).add(e);
            }
          }
          final order = _sectionOrderOf(id);
          // I blocchi vuoti che il file nomina restano: sono blocchi creati
          // (o svuotati) da chi compone il menu.
          final fileNamesBlocks = layout.sectionOrder(id) != null;
          final keys = [
            for (final k in order)
              if (bySection.containsKey(k) || fileNamesBlocks) k,
            for (final k in bySection.keys)
              if (!order.contains(k)) k,
          ];
          return MenuComposerArea(
            id,
            title,
            [
              for (final k in keys)
                MenuComposerBlock(k, [
                  for (final e in bySection[k] ?? const <_MenuEntry>[])
                    MenuComposerItem(
                      id: e.command.id,
                      label: e.command.label,
                      toggle: e.toggle,
                      isNew: !layout.isEmpty &&
                          layout.placeOf(e.command.id) == null,
                    ),
                ]),
            ],
            custom: custom.containsKey(id),
            icon: custom[id]?.icon ?? '',
          );
        }(),
    ];
  }

  /// La schermata in cui si spostano le voci del menu.
  Future<void> _openMenuComposer() => showMenuComposer(
        context,
        areas: _composerAreas(),
        deleted: _menuLayout.deleted,
        onSave: _saveMenuLayout,
        onReset: _resetMenuLayout,
        onSync: _syncMenuNow,
        onConnect: _connectMenuDevice,
        onStatus: _menuSyncStatus,
        onCheckRemoteNewer: _menuRemoteNewer,
        current: () => (areas: _composerAreas(), deleted: _menuLayout.deleted),
      );

  /// Applica e salva la disposizione composta: subito su questo dispositivo e,
  /// se si ha il token, nel repo, cosi' gli altri dispositivi la prendono da
  /// soli. Torna il messaggio da mostrare.
  Future<String> _saveMenuLayout(String json) async {
    final layout = MenuLayout.tryParse(json);
    if (layout == null) throw Exception('disposizione non valida');
    await MenuLayout.save(json);
    _menuLayout = layout;
    if (mounted) setState(() {});
    final prefs = await SharedPreferences.getInstance();
    var token = await savedLogToken();
    if (token == null && !(prefs.getBool('menu_layout_no_sync') ?? false)) {
      if (!mounted) return 'Salvato su questo dispositivo.';
      token = await _askUploadToken();
      if (token == null) {
        await prefs.setBool('menu_layout_no_sync', true);
        return 'Salvato su questo dispositivo. Non lo mando al repo: sugli '
            'altri dispositivi il menu resta com\'e\'.';
      }
      await saveLogToken(token);
    }
    if (token == null) return 'Salvato su questo dispositivo.';
    try {
      await uploadMenuLayout(token, json);
      return 'Salvato. Gli altri dispositivi lo prendono da soli all\'apertura.';
    } on LogTokenRejected catch (e) {
      return 'Salvato su questo dispositivo. ${e.message}';
    } catch (e) {
      return 'Salvato su questo dispositivo. Invio al repo non riuscito: $e';
    }
  }

  /// Torna al menu dell'app su questo dispositivo.
  Future<void> _resetMenuLayout() async {
    await MenuLayout.reset();
    _menuLayout = await MenuLayout.load();
    if (mounted) setState(() {});
  }

  /// Quando si e' guardato l'ultima volta il repo: serve a non rifarlo a ogni
  /// ritorno in primo piano.
  DateTime? _lastMenuPull;

  /// Data e ora di un salvataggio della disposizione, nell'ora del dispositivo.
  String _menuStamp(String? iso) {
    final t = iso == null ? null : DateTime.tryParse(iso)?.toLocal();
    if (t == null) return 'data sconosciuta';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
  }

  /// Confronta la disposizione del repo con quella di questo dispositivo e
  /// prende la piu' recente. Torna il messaggio da mostrare, se ha cambiato
  /// qualcosa e se il token e' stato rifiutato.
  Future<({String message, bool applied, bool rejected})>
      _syncMenuLayout() async {
    final token = await savedLogToken();
    if (token == null) {
      return (
        message: 'Questo dispositivo non e\' collegato: serve il token.',
        applied: false,
        rejected: false,
      );
    }
    final fetched = await fetchMenuLayoutChecked(token);
    switch (fetched.kind) {
      case MenuFetchKind.rejected:
        return (
          message: 'Il token non ha accesso a note1977/note. '
              'Collega di nuovo il dispositivo con quello delle note.',
          applied: false,
          rejected: true,
        );
      case MenuFetchKind.failed:
        return (
          message: 'Non riesco a raggiungere il repo (rete o GitHub). Riprova.',
          applied: false,
          rejected: false,
        );
      case MenuFetchKind.missing:
        return (
          message: 'Sul repo non c\'e\' ancora nessuna disposizione: '
              'premi Salva per crearla.',
          applied: false,
          rejected: false,
        );
      case MenuFetchKind.found:
        break;
    }
    final raw = fetched.body!;
    final remote = MenuLayout.tryParse(raw);
    final remoteAt = remote?.savedAt;
    if (remote == null || remoteAt == null) {
      return (
        message: 'Il file sul repo non e\' una disposizione valida.',
        applied: false,
        rejected: false,
      );
    }
    final local = _menuLayout.savedAt;
    if (local == null || remoteAt.compareTo(local) > 0) {
      await MenuLayout.save(raw);
      _menuLayout = remote;
      if (mounted) setState(() {});
      return (
        message: 'Aggiornato: presa la disposizione del repo, salvata il '
            '${_menuStamp(remoteAt)}.',
        applied: true,
        rejected: false,
      );
    }
    if (remoteAt == local) {
      return (
        message: 'Gia\' allineato: disposizione del ${_menuStamp(local)}.',
        applied: false,
        rejected: false,
      );
    }
    return (
      message: 'Questo dispositivo ha una disposizione piu\' nuova di quella '
          'sul repo (${_menuStamp(local)} contro ${_menuStamp(remoteAt)}): '
          'premi Salva per mandarla.',
      applied: false,
      rejected: false,
    );
  }

  /// Dopo l'apertura e al ritorno in primo piano, se si ha il token, prende
  /// dal repo la disposizione piu' recente: il menu e' lo stesso ovunque senza
  /// fare niente. Non da' mai errori: senza rete o token resta quella che c'e'.
  Future<void> _pullMenuLayout() async {
    _lastMenuPull = DateTime.now();
    try {
      await _syncMenuLayout();
    } catch (_) {}
  }

  /// Il pulsante "Sincronizza ora" del compositore.
  Future<({String message, bool applied})> _syncMenuNow() async {
    _lastMenuPull = DateTime.now();
    try {
      final r = await _syncMenuLayout();
      return (message: r.message, applied: r.applied);
    } catch (e) {
      return (message: 'Sincronizzazione non riuscita: $e', applied: false);
    }
  }

  /// "Collega questo dispositivo": chiede il token delle note, lo salva e
  /// sincronizza subito.
  Future<({String message, bool applied})> _connectMenuDevice() async {
    final token = await _askUploadToken();
    if (token == null) {
      return (message: 'Collegamento annullato.', applied: false);
    }
    await saveLogToken(token);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('menu_layout_no_sync', false);
    try {
      final r = await _syncMenuLayout();
      if (r.rejected) {
        await saveLogToken(null);
        return (
          message: 'Il token non ha accesso a note1977/note e non e\' stato '
              'salvato: serve quello delle note.',
          applied: false,
        );
      }
      return (
        message: 'Dispositivo collegato. ${r.message}',
        applied: r.applied,
      );
    } catch (e) {
      return (message: 'Collegamento non riuscito: $e', applied: false);
    }
  }

  /// La riga di stato del compositore: collegato o no, e di quando e' la
  /// disposizione di questo dispositivo.
  Future<String> _menuSyncStatus() async {
    final token = await savedLogToken();
    final saved = _menuLayout.savedAt;
    final mine = saved == null
        ? 'nessuna disposizione salvata'
        : 'disposizione del ${_menuStamp(saved)}';
    return token == null
        ? 'Dispositivo non collegato · $mine'
        : 'Dispositivo collegato · $mine';
  }

  /// Prima di salvare: se sul repo c'e' una disposizione piu' nuova di quella
  /// di questo dispositivo, torna la frase che lo dice; altrimenti null. Con
  /// rete o token che non vanno non blocca mai il salvataggio.
  Future<String?> _menuRemoteNewer() async {
    try {
      final token = await savedLogToken();
      if (token == null) return null;
      final fetched = await fetchMenuLayoutChecked(token);
      if (fetched.kind != MenuFetchKind.found) return null;
      final remoteAt = MenuLayout.tryParse(fetched.body!)?.savedAt;
      if (remoteAt == null) return null;
      final local = _menuLayout.savedAt;
      if (local != null && remoteAt.compareTo(local) <= 0) return null;
      final mine = local == null
          ? 'questo dispositivo non l\'ha mai salvata'
          : 'questa e\' del ${_menuStamp(local)}';
      return 'Sul repo c\'e\' una disposizione salvata il '
          '${_menuStamp(remoteAt)}, piu\' nuova della tua ($mine). '
          'Salvando la sostituisci.';
    } catch (_) {
      return null;
    }
  }

  static const _menuAreas = <(String, String, IconData)>[
    ('create', 'Crea', Icons.add_circle_outline),
    ('file', 'Apri e salva', Icons.folder_open_outlined),
    ('view', 'Leggi', Icons.visibility_outlined),
    ('pages', 'Pagine', Icons.auto_stories_outlined),
    ('tools', 'Annota e modifica', Icons.draw_outlined),
    ('sign', 'Compila e firma', Icons.verified_outlined),
    ('ocr', 'OCR', Icons.document_scanner_outlined),
    ('export', 'Converti ed esporta', Icons.import_export),
    ('share', 'Stampa e condividi', Icons.print_outlined),
    ('app', 'App', Icons.settings_outlined),
    ('other', 'Altre voci', Icons.more_horiz),
  ];

  /// Titolo di ogni macroarea per id, preparato una volta sola: le voci del
  /// menu lo cercano a ogni costruzione dell'elenco.
  static final _menuAreaTitles = <String, String>{
    for (final (id, title, _) in _menuAreas) id: title,
  };

  /// L'ordine dei blocchi dentro una macroarea (null e' il blocco senza
  /// titolo, in cima); quelli non elencati seguono nell'ordine in cui
  /// compaiono, per esempio i gruppi di strumenti nell'ordine della barra.
  static const _menuSectionOrder = <String, List<String?>>{
    'create': [
      null,
      'Da zero',
      'Da fotocamera e scanner',
      'Da foto',
      'Da altri formati',
      'Importa foto con misura',
    ],
    'file': [null, 'Aprire', 'Recenti', 'Salvare'],
    'view': [
      null,
      'Modalita\'',
      'Ricerca',
      'Ascolto',
      'Schede',
      'Barre',
      'Pannelli',
      'Opzioni di vista',
      'Aspetto e personalizzazione',
      'Guide e righelli',
      'Foglio diviso',
    ],
    'pages': [
      null,
      'Aggiungere pagine',
      'Ritoccare le pagine',
      'Misura e confronto',
    ],
    'sign': [null, 'Firmare', 'Compilare moduli'],
    'export': [null, 'Immagini e testo', 'Word ed Excel', 'In un\'altra app'],
    'share': [null, 'Stampare', 'Inviare'],
    'app': [
      null,
      'Preferenze',
      'Menu',
      'Impostazioni',
      'Novita\'',
      'Diagnostica'
    ],
  };

  /// Cosa apre ogni voce della barra in basso: Crea la schermata Crea,
  /// Strumenti la schermata Strumenti, File il menu con quel gruppo aperto,
  /// Home la schermata Home, Impostazioni le impostazioni.
  /// Una riga breve per ogni strumento della schermata Strumenti. Quelli che
  /// non sono qui (i tanti strumenti di annotazione, pannelli, opzioni)
  /// mostrano il nome del loro blocco.
  static const _toolDescriptions = <String, String>{
    'new-document': 'Crea un documento vuoto',
    'new-window': 'Apri una nuova finestra',
    'scan-document': 'Scansiona un documento con la fotocamera',
    'photos-to-pdf': 'Una foto per ogni pagina',
    'photos-one-sheet': 'Piu\' foto su un solo foglio',
    'custom-sizes': 'Crea, usa ed elimina le tue misure con nome',
    'open-comic': 'Leggi un fumetto in formato .cbz',
    'open-epub': 'Leggi un libro in formato .epub',
    'open-markdown': 'Leggi un file di testo Markdown (.md)',
    'scanner-import': 'Importa da uno scanner',
    'compose-sheet': 'Componi un foglio',
    'open': 'Apri un PDF',
    'save': 'Salva le modifiche',
    'save-as': 'Salva una copia con un altro nome',
    'reduce-file-size': 'Riduci il peso del file',
    'remove-password': 'Apri una copia del PDF senza password',
    'read-aloud': 'Ascolta il testo del documento',
    'insert-document': 'Aggiungi un altro PDF al documento',
    'insert-scan': 'Aggiungi pagine da una scansione',
    'number-pages': 'Numera le pagine',
    'remove-strip': 'Togli lo spazio vuoto',
    'watermark': 'Aggiungi una filigrana',
    'make-fillable': 'Rendi compilabile con campi sulle righe',
    'photo-size': 'Scegli la misura delle foto',
    'compare': 'Confronta con un altro documento',
    'digital-signature': 'Firma il documento',
    'manage-signatures': 'Cambia, rinomina o elimina le firme salvate',
    'import-form-data': 'Importa ed esporta i dati dei moduli',
    'ocr': 'Riconosci il testo di una scansione',
    'open-without-ocr': 'Apri l\'originale senza il testo riconosciuto',
    'export-image': 'Salva le pagine come immagini',
    'export-text': 'Salva il testo del documento',
    'export-word': 'Converti in Word',
    'export-excel': 'Converti in Excel',
    'export-excel-zone': 'Converti in Excel una zona scelta',
    'export-csv': 'Salva le tabelle e il testo come CSV',
    'open-in-word': 'Apri una copia in Word',
    'open-in-excel': 'Apri una copia in Excel',
    'print': 'Stampa il documento',
    'print-paced': 'Stampa un foglio alla volta, con pausa, sulla stampante in rete',
    'deferred-print': 'Metti in coda per stampare dopo',
    'share': 'Condividi il file',
    'whatsapp': 'Invia su WhatsApp',
    'whatsapp-contact': 'Invia al contatto salvato',
    'settings': 'Cambia le impostazioni',
    'updates': 'Cerca aggiornamenti',
  };

  /// La scheda della schermata Strumenti per ogni gruppo del menu.
  static ToolTab _toolTabOf(String area) => switch (area) {
        'view' => ToolTab.read,
        'create' => ToolTab.create,
        'pages' || 'tools' || 'sign' || 'ocr' => ToolTab.edit,
        'export' => ToolTab.convert,
        _ => ToolTab.other,
      };

  /// La schermata Strumenti: le voci del menu (le stesse, con la stessa
  /// disponibilita') in schede e in una griglia a 2 colonne. Si chiude da
  /// sola quando si sceglie.
  Future<void> _openTools() {
    final titles = {for (final (id, title, _) in _allMenuAreas()) id: title};
    final items = <ToolItem>[
      for (final e in _commandEntries())
        if (titles.containsKey(e.area) && _menuShows(e.command))
          ToolItem(
            id: e.command.id.replaceFirst('menu-', ''),
            icon: e.command.icon,
            title: e.command.label.replaceAll('…', '').trim(),
            description:
                _toolDescriptions[e.command.id.replaceFirst('menu-', '')] ??
                    e.section ??
                    titles[e.area]!,
            tab: _toolTabOf(e.area),
            run: e.command.run,
          ),
    ];
    return Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => ToolsScreen(items: items)),
    );
  }

  /// La schermata Crea: le voci del gruppo Crea del menu (le stesse, con la
  /// stessa disponibilita') in una griglia. Si chiude da sola quando si sceglie.
  Future<void> _openCreate() {
    // L'elenco delle creazioni si riempie da solo appena letto.
    unawaited(CreatedStore.instance.load());
    final bySection = <String?, List<CreateAction>>{};
    for (final e in _commandEntries()) {
      if (e.area != 'create' || !e.command.enabled) continue;
      (bySection[e.section] ??= []).add(CreateAction(
        id: e.command.id.replaceFirst('menu-', ''),
        icon: e.command.icon,
        label: e.command.label.replaceAll('…', '').trim(),
        run: e.command.run,
      ));
    }
    final order = _menuSectionOrder['create'] ?? const <String?>[];
    final keys = [
      for (final k in order)
        if (bySection.containsKey(k)) k,
      for (final k in bySection.keys)
        if (!order.contains(k)) k,
    ];
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CreateScreen(
          store: CreatedStore.instance,
          onOpenCreated: _openCreated,
          sections: [
            for (final k in keys)
              CreateSection(title: k, actions: bySection[k]!),
          ],
        ),
      ),
    );
  }

  /// Riapre una creazione dell'elenco: la scheda se e' ancora aperta, altrimenti
  /// il file recente con lo stesso nome (se salvato).
  void _openCreated(CreatedFile created) {
    final open = _tabs.indexWhere((t) => t.title == created.title);
    if (open >= 0) {
      setState(() => _activeIndex = open);
      return;
    }
    for (final r in _recents.items) {
      if (r.title == created.title && r.isReopenable) {
        unawaited(_openRecent(r));
        return;
      }
    }
    _toast('"${created.title}" non e\' piu\' aperto e non risulta salvato.');
  }

  // ---- barra del documento stile tesone --------------------------------

  /// Dopo Commento la barra in basso cambia (Commento, Evidenzia, Sottolinea,
  /// Barra, Disegna, Altri strumenti); la freccia in alto la riporta com'era.
  void _onShowDisabledMenuChanged() {
    if (!mounted) return;
    setState(() {});
  }

  /// Se una voce del menu compare: quelle usabili sempre; quelle che ora non
  /// si possono usare solo se nelle Impostazioni si e' scelto di vederle (in
  /// grigio chiaro). Nella ricerca restano comunque tutte.
  bool _menuShows(AppCommand command) =>
      command.enabled || ShowDisabledMenuSetting.instance.value;

  void _onTesoneBarChanged() {
    if (!mounted) return;
    setState(() {});
  }

  final Map<DocumentTab, bool> _styleStripShown = {};

  /// Quando la barra dello stile compare o sparisce la vista cambia altezza:
  /// zoom e posizione devono restare quelli di prima, quindi si salvano ora
  /// e si rimettono a layout fatto.
  void _keepViewportWithStyleStrip(
      DocumentTab tab, PdfEditingController session) {
    final shown = TesoneStyleStrip.shownFor(session);
    final was = _styleStripShown[tab];
    _styleStripShown[tab] = shown;
    if (was == null || was == shown) return;
    final viewer = tab.viewer;
    final saved = viewer?.captureViewport();
    if (viewer == null || saved == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) viewer.restoreViewport(saved);
    });
  }

  void _onSearchOpen() {
    if (mounted) setState(() {});
  }

  /// True se la barra stile tesone e' accesa e c'e' un documento modificabile.
  bool _tesoneOn(DocumentTab? tab) =>
      TesoneBarSetting.instance.value && tab != null && tab.session != null;

  Map<String, AppCommand> _commandsById() => {
        for (final e in _commandEntries()) e.command.id: e.command,
      };

  PreferredSizeWidget _buildTesoneAppBar(DocumentTab tab,
      {PdfHeaderParts? parts}) {
    final byId = _commandsById();
    final searchPart = parts?.searchToggle ?? parts?.search;
    Widget slot(Widget child) => Expanded(child: Center(child: child));
    final session = tab.session;
    // Annulla e Ripeti, ognuno col suo posto: insieme si accavallavano
    Widget history(String id, String tip, IconData icon,
            bool Function() can, VoidCallback run) =>
        ListenableBuilder(
          listenable: session!,
          builder: (context, _) => IconButton(
            key: ValueKey(id),
            tooltip: tip,
            icon: Icon(icon),
            visualDensity: VisualDensity.compact,
            onPressed: can() ? run : null,
          ),
        );
    // Un documento aperto in sola lettura si modifica con la matita (come
    // nella barra normale): senza, gli strumenti in basso restano grigi.
    final reading = _reading(tab) || _readOnlyChoice;
    final row = Row(
        children: [
          // il campo di ricerca resta lo stesso, aperto o chiuso: ricreato
          // nasceva chiuso e la ricerca non si apriva
          if (searchPart != null)
            Expanded(
              key: const ValueKey('tesone-search-slot'),
              child: Center(child: searchPart),
            ),
          if (session != null && reading)
            slot(IconButton(
              key: const ValueKey('start-editing'),
              tooltip: 'Modifica',
              icon: const Icon(Icons.edit),
              visualDensity: VisualDensity.compact,
              onPressed: () => setState(() {
                tab.readMode = false;
                _readOnlyChoice = false;
              }),
            )),
          // Annulla e Ripeti ci sono sempre, anche in sola lettura
          if (session != null) ...[
            slot(history('tesone-undo', 'Annulla', Icons.undo,
                () => session.canUndo, session.undo)),
            slot(history('tesone-redo', 'Ripeti', Icons.redo,
                () => session.canRedo, session.redo)),
          ],
          slot(IconButton(
            key: const ValueKey('tesone-switch-off'),
            tooltip: 'Cambia barra: barra normale',
            icon: const Icon(Icons.swap_horiz),
            visualDensity: VisualDensity.compact,
            onPressed: () => unawaited(TesoneBarSetting.instance.save(false)),
          )),
          slot(_buildTesoneQuickMenu(tab, byId)),
        ],
      );
    final searchRow = pdfSearchOpen.value ? parts?.searchRow : null;
    final ocrRow = _ocr.status.value != null;
    return AppBar(
      key: const ValueKey('tesone-app-bar'),
      automaticallyImplyLeading: false,
      leadingWidth: 56,
      // al posto della freccia c'e' l'icona blu che apre il menu
      leading: _buildAppMenu(tab),
      titleSpacing: 0,
      title: row,
      // La ricerca e l'indicatore dell'OCR hanno ognuno una riga sua
      bottom: searchRow == null && !ocrRow
          ? null
          : PreferredSize(
              preferredSize: Size.fromHeight(
                  (searchRow != null ? 52 : 0) + (ocrRow ? 44 : 0)),
              child: Column(children: [
                if (searchRow != null) SizedBox(height: 52, child: searchRow),
                if (ocrRow)
                  SizedBox(
                    height: 44,
                    child: ValueListenableBuilder<OcrJobStatus?>(
                      valueListenable: _ocr.status,
                      builder: (context, status, _) => status == null
                          ? const SizedBox.shrink()
                          : Center(
                              child: OcrStatusChip(
                                  status: status,
                                  fast: FastOcr.selected,
                                  onCancel: _onOcrCancel),
                            ),
                    ),
                  ),
              ]),
            ),
    );
  }

  /// I tre puntini: i comandi rapidi (leggere, condividere, salvare,
  /// stampare) e, in fondo, il menu completo.
  Widget _buildTesoneQuickMenu(DocumentTab tab, Map<String, AppCommand> byId) {
    final reflow = byId['view-reflow'];
    final entries = <(IconData, String, VoidCallback)>[
      (
        Icons.volume_up_outlined,
        'Leggi ad alta voce',
        () => unawaited(_readPageAloud(tab)),
      ),
      if (reflow != null && reflow.enabled)
        (Icons.article_outlined, reflow.label, reflow.run),
      (
        Icons.share_outlined,
        'Condividi',
        () => unawaited(_shareDocument(tab)),
      ),
      for (final (id, icon, label) in [
        ('save', Icons.save_outlined, 'Salva'),
        ('save-as', Icons.save_as_outlined, 'Salva con nome'),
        ('print', Icons.print_outlined, 'Stampa'),
      ])
        if (byId[id] case final c? when c.enabled) (icon, label, c.run),
      (
        Icons.apps_outlined,
        'Menu completo…',
        () => unawaited(_showAppMenu(tab)),
      ),
    ];
    return PopupMenuButton<int>(
      key: const ValueKey('tesone-more'),
      tooltip: 'Altro',
      icon: const Icon(Icons.more_vert),
      onSelected: (i) => entries[i].$3(),
      itemBuilder: (context) => [
        for (var i = 0; i < entries.length; i++)
          PopupMenuItem<int>(
            key: ValueKey('tesone-more-$i'),
            value: i,
            child: Row(children: [
              Icon(entries[i].$1, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(entries[i].$2)),
            ]),
          ),
      ],
    );
  }

  Widget _buildTesoneToolbar(DocumentTab tab) {
    final byId = _commandsById();
    // acceso e armato leggendo lo strumento vero, non il catalogo dei comandi
    bool isOn(String id) {
      final session = tab.session;
      if (session == null || id == 'tool-select') return false;
      if (id.startsWith('markup-')) {
        return session.markupTool?.name == id.substring(7);
      }
      return id.startsWith('tool-') && session.tool?.name == id.substring(5);
    }

    void start(AppCommand c) {
      final session = tab.session;
      final commands = tab.commands;
      // col dito si disegna: se l'impostazione era spenta il foglio scorreva
      if (session != null &&
          (c.id == 'tool-ink' ||
              c.id == 'tool-highlight' ||
              c.id == 'tool-eraser')) {
        session.preferences.fingerDrawsInk = true;
      }
      // la gomma cancella solo dove passa il dito, non tutto il tratto
      if (session != null && c.id == 'tool-eraser') {
        session.preferences.eraserWholeStroke = false;
      }
      if (c.id.startsWith('markup-') && commands != null) {
        commands.applyMarkup(PdfMarkupKind.values.byName(c.id.substring(7)));
      } else if (c.id == 'tool-highlight' &&
          session != null &&
          commands != null) {
        if (session.tool != PdfEditTool.highlight) {
          commands.toggleToolNow(PdfEditTool.highlight);
        }
      } else {
        c.run();
      }
    }

    // file aperto in sola lettura: i pulsanti restano attivi, sbloccano il
    // file come la matita e poi avviano lo strumento
    final locked = !(_active?.autoOcrRunning ?? false) &&
        (_readOnlyChoice || _reading(tab));
    void unlockAndRun(String id) {
      setState(() {
        tab.readMode = false;
        _readOnlyChoice = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final c = _commandsById()[id];
        if (c != null && c.enabled) start(c);
      });
    }

    TesoneChoice? choice(String id, String label, [IconData? icon]) {
      final c = byId[id];
      if (c == null || (!c.enabled && !locked)) return null;
      return TesoneChoice(
          id: id,
          icon: icon ?? c.icon,
          label: label,
          run: locked ? () => unlockAndRun(id) : () => start(c));
    }

    TesoneBarItem item(
      String id,
      IconData icon,
      String label, {
      String? command,
      VoidCallback? onTap,
      List<TesoneChoice?> choices = const [],
    }) {
      // i singoli strumenti del pulsante, con il gruppo a cui appartengono
      // (Firma ha un secondo menu: Inserisci e Modifica)
      final leaves = <String, (TesoneChoice, TesoneChoice)>{};
      for (final x in choices) {
        if (x == null) continue;
        if (x.choices.isEmpty) {
          leaves[x.id] = (x, x);
        } else {
          for (final y in x.choices) {
            if (y.id != 'signature-edit') leaves[y.id] = (x, y);
          }
        }
      }
      // acceso anche se e' attivo uno strumento scelto con il tap lungo
      String? active;
      for (final x in [command, ...leaves.keys]) {
        if (x != null && isOn(x)) {
          active = x;
          break;
        }
      }
      // lo strumento scelto con il tap lungo resta quello del pulsante
      final remembered = TesoneBarChoices.instance.of(id);
      final chosenId = leaves.containsKey(remembered) ? remembered : command;
      final chosen = leaves[active ?? chosenId];
      final cmd = byId[chosen?.$2.id ?? command];
      final unlock = locked && onTap == null && cmd != null;
      // il secondo tocco spegne
      final off = active == null
          ? null
          : active.startsWith('markup-')
              ? () {
                  tab.session?.markupTool = null;
                }
              : byId['tool-select']?.run;
      // il pulsante prende nome e simbolo dello strumento scelto o in uso
      final current = chosen?.$1;
      // la scelta fatta col tap lungo si ricorda per le prossime volte
      TesoneChoice remember(TesoneChoice y) => TesoneChoice(
            id: y.id,
            icon: y.icon,
            label: y.label,
            run: () {
              unawaited(TesoneBarChoices.instance.save(id, y.id));
              y.run();
            },
          );
      return TesoneBarItem(
        id: id,
        icon: current?.icon ?? icon,
        label: current?.label ?? label,
        enabled: onTap != null || unlock || (cmd?.enabled ?? false),
        selected: active != null,
        run: off ??
            onTap ??
            (unlock ? () => unlockAndRun(cmd!.id) : null) ??
            (cmd == null ? null : () => start(cmd)) ??
            () {},
        choices: [
          for (final x in choices)
            if (x != null)
              if (x.choices.isEmpty)
                remember(x)
              else
                TesoneChoice(
                  id: x.id,
                  icon: x.icon,
                  label: x.label,
                  run: x.run,
                  choices: [
                    for (final y in x.choices)
                      if (y.id == 'signature-edit') y else remember(y),
                  ],
                ),
        ],
      );
    }

    final more = item('more', Icons.apps_outlined, 'Altri strumenti',
        onTap: () => unawaited(_openMoreTools()));
    final items = [
      item('edit', Icons.edit_note_outlined, 'Modifica PDF',
          command: byId.containsKey('tool-content')
              ? 'tool-content'
              : 'tool-freeText'),
      item('comment', Icons.chat_bubble_outline, 'Commento',
          command: 'tool-note',
          choices: [
            choice('tool-note', 'Nota'),
            choice('tool-freeText', 'Testo libero'),
            choice('tool-stamp', 'Timbro'),
          ]),
      item('highlight', Icons.border_color_outlined, 'Evidenzia',
          command: 'markup-highlight',
          choices: [
            choice('markup-highlight', 'Evidenzia',
                Icons.border_color_outlined),
            choice('markup-underline', 'Sottolinea',
                Icons.format_underlined),
            choice(
                'markup-strikeOut', 'Barra', Icons.format_strikethrough),
            choice('markup-squiggly', 'Ondulato'),
            choice('tool-highlight', 'Evidenzia a mano',
                Icons.brush_outlined),
          ]),
      item('draw', Icons.draw_outlined, 'Disegna',
          command: 'tool-ink',
          choices: [
            choice('tool-ink', 'Disegna', Icons.draw_outlined),
            choice('tool-eraser', 'Gomma', Icons.auto_fix_normal),
          ]),
      item('sign', Icons.history_edu_outlined, 'Compila e firma',
          command: 'tool-signature',
          choices: [
            _signatureChoice(tab, choice('tool-signature', 'Firma')),
            choice('tool-form', 'Compila modulo'),
            choice('menu-digital-signature', 'Firma digitale'),
          ]),
      more,
    ];
    return TesoneToolbar(items: items);
  }

  /// "Firma" nella barra veloce: un secondo menu con Inserisci (mette la
  /// firma sul foglio) e Modifica (le firme salvate: rifare, rinominare,
  /// eliminare).
  TesoneChoice? _signatureChoice(DocumentTab tab, TesoneChoice? insert) {
    final session = tab.session;
    if (insert == null || session == null) return insert;
    return TesoneChoice(
      id: 'signature',
      icon: insert.icon,
      label: insert.label,
      run: insert.run,
      choices: [
        TesoneChoice(
            id: insert.id,
            icon: Icons.add,
            label: 'Inserisci',
            run: insert.run),
        TesoneChoice(
            id: 'signature-edit',
            icon: Icons.edit_outlined,
            label: 'Modifica',
            run: () => unawaited(_editSignatures(session))),
      ],
    );
  }

  /// La finestra delle firme salvate.
  Future<void> _editSignatures(PdfEditingController controller) {
    Future<PdfInkSignature?> draw(BuildContext context,
            [PdfInkSignature? initial]) =>
        PdfEditorPresenter.of(context).signature(
          context,
          PdfSignatureRequest(
            initialColor: initial == null
                ? controller.color
                : Color(0xFF000000 | initial.color),
            initialStrokeWidth:
                initial?.strokeWidth ?? controller.preferences.strokeWidth,
          ),
        );
    PdfSavedSignature saved(PdfSavedSignature old) =>
        controller.savedSignatures.firstWhere((e) => e.id == old.id);
    return showPdfSignatureLibrary(
      context,
      signatures: controller.savedSignatures,
      activeId: controller.activeSavedSignature?.id,
      onAdd: (context) async {
        final drawing = await draw(context);
        return drawing == null ? null : controller.addSavedSignature(drawing);
      },
      onRename: (context, signature) async {
        final name = await showPdfTextPrompt(
          context,
          title: 'Rinomina firma',
          initial: signature.name,
          multiline: false,
        );
        if (name == null ||
            !controller.renameSavedSignature(signature, name)) {
          return null;
        }
        return saved(signature);
      },
      onRedraw: (context, signature) async {
        final drawing = await draw(context, signature.signature);
        if (drawing == null ||
            !controller.redrawSavedSignature(signature, drawing)) {
          return null;
        }
        return saved(signature);
      },
      onSelect: controller.selectSavedSignature,
      onDelete: controller.removeSavedSignature,
    );
  }

  /// "Altri strumenti": tutto cio' che inserisce foto, fogli, scansioni o
  /// porzioni di PDF nel documento o ne crea uno nuovo.
  Future<void> _openMoreTools() {
    final byId = _commandsById();
    List<MoreToolTile> tiles(List<String> ids) => [
          for (final id in ids)
            if (byId[id] case final c? when c.enabled)
              MoreToolTile(
                id: id,
                icon: c.icon,
                label: c.label.replaceAll('…', '').trim(),
                run: c.run,
              ),
        ];
    final insert = tiles([
      'menu-insert-document',
      'menu-insert-scan',
      'menu-photos-one-sheet',
      'menu-photos-to-pdf',
      'menu-compose-sheet',
      'menu-scanner-import',
      'menu-photo-size',
      'menu-custom-sizes',
      'tool-image',
    ]);
    final sized = tiles([
      'menu-import-auto',
      'menu-import-cards',
      'menu-import-passport',
      'menu-import-photoid',
      'menu-import-a4',
      'menu-import-other',
    ]);
    return showMoreToolsSheet(
      context,
      title: 'Altri strumenti',
      sections: [
        if (insert.isNotEmpty)
          MoreToolsSection(title: 'Inserisci foto, fogli e PDF', tiles: insert),
        if (sized.isNotEmpty)
          MoreToolsSection(title: 'Importa foto con misura', tiles: sized),
      ],
    );
  }

  /// Sopra la pagina, per qualche secondo dopo l'apertura, il nome del file.
  Widget _withTesoneTitle(DocumentTab? tab, Widget body) {
    if (!_tesoneOn(tab)) return body;
    return Stack(
      fit: StackFit.expand,
      children: [
        body,
        Positioned(
          top: 12,
          left: 16,
          right: 16,
          child: Center(
            child: _TesoneTitlePill(key: ObjectKey(tab), title: tab!.title),
          ),
        ),
      ],
    );
  }

  /// La Home: scorciatoie per cominciare e i file recenti, con stella e
  /// "sul dispositivo". Si chiude da sola quando si sceglie qualcosa.
  static const _homeRouteName = 'appHome';

  Future<void> _openHome() => Navigator.of(context).push<void>(
        MaterialPageRoute(
            settings: const RouteSettings(name: _homeRouteName),
            builder: (_) => _homeScreen()),
      );

  /// La Home; [embedded] quando e' la schermata iniziale al posto del benvenuto.
  HomeScreen _homeScreen({bool embedded = false}) => HomeScreen(
        embedded: embedded,
        fileInfo: readFileInfo,
        recents: _recents,
        thumbnails: _recentThumbnails,
        onOpenRecent: _openRecent,
        shortcuts: [
          HomeShortcut(
            id: 'open',
            icon: Icons.folder_open_outlined,
            label: 'Apri',
            run: () => unawaited(_pickAndOpen()),
          ),
          HomeShortcut(
            id: 'new-document',
            icon: Icons.note_add_outlined,
            label: 'Nuovo',
            run: () => unawaited(_newDocument()),
          ),
          HomeShortcut(
            id: 'scan-document',
            icon: Icons.document_scanner_outlined,
            label: 'Scansione',
            run: () => unawaited(_newDocumentFromScan()),
          ),
          HomeShortcut(
            id: 'photos-to-pdf',
            icon: Icons.collections_outlined,
            label: 'Foto in PDF',
            run: () => unawaited(_photosToPdf()),
          ),
          HomeShortcut(
            id: 'photos-one-sheet',
            icon: Icons.photo_library_outlined,
            label: 'Foto su un foglio',
            run: () => unawaited(_photosOnOneSheet()),
          ),
          HomeShortcut(
            id: 'open-comic',
            icon: Icons.auto_stories_outlined,
            label: 'Fumetto',
            run: () => unawaited(_openComic()),
          ),
        ],
      );

  void _onBottomBar(BottomBarItem item, DocumentTab? tab) {
    // La barra comparsa dal pulsante del menu sparisce appena si sceglie.
    BottomBarPeek.visible.value = false;
    switch (item) {
      case BottomBarItem.home:
        unawaited(_openHome());
      case BottomBarItem.create:
        unawaited(_openCreate());
      case BottomBarItem.file:
        unawaited(_showAppMenu(tab, openGroup: 'file'));
      case BottomBarItem.tools:
        unawaited(_openTools());
      case BottomBarItem.settings:
        unawaited(showAppSettings(
          context,
          prefs: _prefs,
          recents: _recents,
          onOpenDevTools: kDevToolsEnabled ? _toggleDevTools : null,
          autoOcr: _autoOcr,
        ));
    }
  }

  Future<void> _showAppMenu(DocumentTab? tab, {String? openGroup}) async {
    final l = appL10n(context);
    final menuTimer = Stopwatch()..start();
    // Nel menu le voci che ora non si possono usare (niente documento aperto,
    // sola lettura) compaiono, in grigio chiaro, solo se nelle Impostazioni si
    // e' scelto di vederle; restano sempre nella ricerca, spente e con il
    // motivo.
    final entries = [
      for (final e in _commandEntries())
        if (_menuShows(e.command)) e,
    ];
    final groups = <AppMenuGroup>[];
    for (final (id, title, icon) in _orderedMenuAreas()) {
      final inArea = [
        for (final e in entries)
          if (e.area == id) e,
      ];
      if (inArea.isEmpty) continue;
      final bySection = <String?, List<_MenuEntry>>{};
      for (final e in inArea) {
        (bySection[e.section] ??= []).add(e);
      }
      final order = _sectionOrderOf(id);
      final keys = [
        for (final k in order)
          if (bySection.containsKey(k)) k,
        for (final k in bySection.keys)
          if (!order.contains(k)) k,
      ];
      groups.add(AppMenuGroup(
        id: id,
        title: title,
        icon: icon,
        open: id == openGroup,
        sections: [
          for (final k in keys)
            AppMenuSection(
              [for (final e in bySection[k]!) e.command],
              title: k,
              toggles: bySection[k]!.every((e) => e.toggle),
            ),
        ],
      ));
    }
    // Sul telefono l'intestazione non mostra il titolo: sta in cima al menu e
    // toccandolo si rinomina il documento.
    final titled = tab != null && tab.title.isNotEmpty ? tab : null;
    final canRename = titled != null && titled.session != null;
    final prepareMs = menuTimer.elapsedMilliseconds;
    // Misura per il Log: tempo per preparare le voci e tempo fino al primo
    // disegno del menu (due fotogrammi dopo l'apertura).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        AppPerf.instance.menu.add(menuTimer.elapsedMilliseconds.toDouble());
        AppLog.instance.info(
            'Prestazioni',
            'Menu: voci ${entries.length} preparate in $prepareMs ms, '
                'primo disegno dopo ${menuTimer.elapsedMilliseconds - prepareMs} ms');
      });
    });
    final action = await showAppMenu(
      context,
      groups: groups,
      searchLabel: l.editorMenuSearchActions,
      searchShortcut: _menuShortcut('K'),
      onSearch: () => unawaited(_openCommandPalette()),
      title: titled?.title,
      onRename: titled != null && canRename
          ? () => unawaited(_renameDocument(titled))
          : null,
    );
    if (!mounted) return;
    action?.call();
  }

  ({String read, String stop, String page}) _readAloudTexts() =>
      readAloudLabels(Localizations.localeOf(context).languageCode);

  /// Legge ad alta voce [text] con la voce di sistema.
  Future<void> _readAloud(String text) => ReadAloud.instance.speak(
        text,
        languageTag:
            readAloudLanguageTag(Localizations.localeOf(context).languageCode),
      );

  /// Legge tutto il testo della pagina che si sta guardando; se sta già
  /// leggendo, ferma la lettura. Il testo di una scansione c'è dopo l'OCR.
  Future<void> _readPageAloud(DocumentTab tab) async {
    if (ReadAloud.instance.speaking.value) {
      await ReadAloud.instance.stop();
      return;
    }
    final viewer = tab.viewer;
    if (viewer == null) return;
    viewer.selectAllTextOn(viewer.currentPage);
    final text = viewer.selectedText;
    viewer.clearSelection();
    if (text.trim().isEmpty) {
      _toast(Localizations.localeOf(context).languageCode == 'it'
          ? 'Nessun testo da leggere in questa pagina. Se è una scansione, fai prima l\'OCR.'
          : 'No text to read on this page. For a scan, run OCR first.');
      return;
    }
    await _readAloud(text);
  }

  /// Il gruppo "Pagine" della griglia strumenti, accanto a Marcatura e
  /// Forme: inserire pagine, numerarle, filigrana, togliere spazio vuoto.
  PdfToolGroup _pagesToolGroup(DocumentTab tab) {
    PdfToolEntry entry(String id, IconData icon, String label,
            Future<void> Function() run) =>
        PdfToolEntry.command(PdfCommand(
          id: 'pages-$id',
          icon: icon,
          label: (_) => label,
          invoke: (_) => run(),
        ));
    return PdfToolGroup(
      'pages',
      Icons.auto_stories_outlined,
      [
        entry('insert-document', Icons.post_add_outlined, 'Inserisci PDF',
            () => _insertDocument(tab)),
        entry('insert-scan', Icons.add_a_photo_outlined, 'Inserisci scansione',
            () => _insertScan(tab)),
        entry('number', Icons.format_list_numbered, 'Numera le pagine',
            () => _numberPages(tab)),
        entry('watermark', Icons.water_drop_outlined, 'Filigrana',
            () => _addWatermark(tab)),
        entry('remove-strip', Icons.compress, 'Togli spazio vuoto',
            () => _removePageStrip(tab)),
      ],
      labelBuilder: (_) => 'Pagine',
    );
  }

  Widget _buildTabsTitle() {
    if (!_isCompactWidth(context)) return _buildTabStrip();
    final tab = _active;
    Widget title = MiddleEllipsisText(
      tab?.title.isEmpty ?? true ? appL10n(context).editorUntitled : tab!.title,
      hidePdfExtension: tab?.title.isNotEmpty ?? false,
    );
    if (_usesMobileShare && tab?.session != null) {
      title = Semantics(
        button: true,
        child: Tooltip(
          message: appL10n(context).rename,
          child: InkWell(
            key: const ValueKey('mobile-document-title'),
            onTap: () => unawaited(_renameDocument(tab!)),
            child: ConstrainedBox(
              constraints:
                  const BoxConstraints(minHeight: kMinInteractiveDimension),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: title,
              ),
            ),
          ),
        ),
      );
    }
    if (_nativeTabDragging && tab?.session != null) {
      title = _buildNativeTabDragSource(tab!, title);
    }
    return _buildCompactTabDropTarget(title);
  }

  Widget _buildEmptyTabsTitle() {
    if (_isCompactWidth(context)) {
      return _buildCompactTabDropTarget(const Text('DartPDF'));
    }
    // Keep a real drop target in an otherwise empty desktop window. This is
    // the natural destination after New window, and lets the first dragged tab
    // populate it without requiring a placeholder document.
    return _buildTabDropSurface(
      const Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text('DartPDF'),
      ),
    );
  }

  Widget _buildCompactTabDropTarget(Widget child) {
    if (!_nativeTabDragging) return child;
    // Narrow desktop windows use the compact single-title chrome. It cannot
    // expose a precise insertion slot, but remains a valid append target.
    return _buildTabDropSurface(
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: child,
      ),
    );
  }

  Widget _buildTabDropSurface(Widget child) {
    final coordinator = _registeredTabDragCoordinator;
    Widget buildSurface() {
      final targeted = coordinator?.insertionIndexFor(windowHandle) != null;
      final scheme = Theme.of(context).colorScheme;
      return _tabStripGeometry(AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        height: documentTabStripHeight,
        width: double.infinity,
        foregroundDecoration: targeted
            ? BoxDecoration(
                color: scheme.primary.withAlpha(0x18),
                border: Border.all(color: scheme.primary, width: 2),
                borderRadius: BorderRadius.circular(8),
              )
            : null,
        child: child,
      ));
    }

    if (coordinator == null) return buildSurface();
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) => buildSurface(),
    );
  }

  // the editor's own compact breakpoint, so the app's tabs, devtools and
  // header switch layout at the same width as the editor's panels
  bool _isCompactWidth(BuildContext context) =>
      MediaQuery.sizeOf(context).width < _appCompactWidth;

  /// Wraps the body in a passive [Listener] that feeds the devtools touch-input
  /// log. It is not a gesture recognizer, so it never joins the arena and
  /// cannot affect panning/zoom; the callbacks no-op unless the log is on.
  /// Gated on [kDevToolsEnabled] so a stripped build carries no wrapper.
  Widget _devToolsPointerLog(Widget body) {
    if (!kDevToolsEnabled) return body;
    final tools = AppDevTools.instance;
    return Listener(
      onPointerDown: tools.logPointerEvent,
      onPointerMove: tools.logPointerEvent,
      onPointerUp: tools.logPointerEvent,
      onPointerCancel: tools.logPointerEvent,
      child: body,
    );
  }

  Widget _buildMobileTabsButton() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: IconButton(
        key: const ValueKey('mobile-tabs-button'),
        tooltip: appL10n(context).editorOpenTabs,
        icon: Badge(
          label: Text(
            '${_tabs.length}',
            key: const ValueKey('mobile-tabs-count'),
          ),
          child: const Icon(Icons.tab_outlined),
        ),
        onPressed: _showTabsSheet,
      ),
    );
  }

  Future<void> _showTabsSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          return SafeArea(
            top: false,
            child: SizedBox(
              height: MediaQuery.sizeOf(sheetContext).height * 0.72,
              child: _buildTabsGrid(
                sheetContext,
                setOverlayState: setSheetState,
                keyPrefix: 'mobile',
                headerTopPadding: 0,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showTabsDialog() async {
    await showPdfDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final viewport = MediaQuery.sizeOf(dialogContext);
          final width = viewport.width > 888 ? 840.0 : viewport.width - 48;
          final height = viewport.height > 688 ? 640.0 : viewport.height - 48;
          return Dialog(
            key: const ValueKey('desktop-tabs-dialog'),
            clipBehavior: Clip.antiAlias,
            child: SizedBox(
              width: width,
              height: height,
              child: _buildTabsGrid(
                dialogContext,
                setOverlayState: setDialogState,
                keyPrefix: 'desktop',
                headerTopPadding: 12,
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabsGrid(
    BuildContext overlayContext, {
    required StateSetter setOverlayState,
    required String keyPrefix,
    required double headerTopPadding,
  }) {
    // Refresh the modal grid after a mutation (or dismiss it once no tabs
    // remain); it does not rebuild off the screen's setState.
    void refreshOverlay() {
      if (!mounted || !overlayContext.mounted) return;
      if (_tabs.isEmpty) {
        Navigator.of(overlayContext).pop();
      } else {
        setOverlayState(() {});
      }
    }

    void activate(int index) {
      setState(() => _activeIndex = index);
      unawaited(_persistSession());
      Navigator.of(overlayContext).pop();
    }

    return DocumentTabsOverview<DocumentTab>(
      tabs: _tabs,
      activeIndex: _activeIndex,
      keyPrefix: keyPrefix,
      headerTopPadding: headerTopPadding,
      labels: _documentTabsLabels(context),
      // A desktop dialog is typed into straight away; on a phone focusing the
      // field would raise the keyboard over the grid the user came to see.
      autofocusSearch: keyPrefix == 'desktop',
      onOpen: () {
        Navigator.of(overlayContext).pop();
        unawaited(_pickAndOpen());
      },
      onActivate: activate,
      shareLabel: _usesMobileShare
          ? WidgetsLocalizations.of(context).shareButtonLabel
          : appL10n(context).editorSaveCopies,
      shareIcon: _usesMobileShare ? Icons.share_outlined : Icons.save_alt,
      onShare: _shareTabs,
      onCloseTabs: (tabs) async {
        await _closeTabs(tabs);
        refreshOverlay();
      },
      tileBuilder: (context, index, selection) {
        final tab = _tabs[index];
        return _MobileTabTile(
          key: ValueKey('$keyPrefix-tab-${tab.hashCode}'),
          tab: tab,
          storedThumbnails: _recentThumbnails,
          selected: index == _activeIndex,
          selection: selection,
          onTap: () => activate(index),
          onClose: () async {
            await _closeTabs([tab]);
            refreshOverlay();
          },
          onContextMenu: (position) {
            // Re-resolve by identity: the grid can reorder under us.
            final i = _tabs.indexOf(tab);
            if (i < 0) return;
            unawaited(
              _showTabMenu(i, position, onChanged: refreshOverlay),
            );
          },
        );
      },
    );
  }

  /// Moves the tab at [oldIndex] to [newIndex] (drag-reorder), keeping the
  /// currently active document active wherever it lands. [newIndex] is already
  /// adjusted for the removed item (the `onReorderItem` convention).
  void _reorderTabs(int oldIndex, int newIndex) {
    setState(() => _tabSet.reorder(oldIndex, newIndex));
    unawaited(_persistSession());
  }

  /// Ordina tutte le schede con [compare] (a parita' resta l'ordine di prima)
  /// e tiene attivo il documento che era attivo, ovunque finisca.
  void _sortTabs(int Function(DocumentTab a, DocumentTab b) compare) {
    if (_tabs.length < 2) return;
    setState(() => _tabSet.sort(compare));
    unawaited(_persistSession());
  }

  Widget _buildTabStrip() {
    final coordinator = _registeredTabDragCoordinator;
    Widget buildStrip() => _tabStripGeometry(
          DocumentTabStrip<DocumentTab>(
            tabs: _tabs,
            controller: _tabStripController,
            labels: _documentTabsLabels(context),
            tabBuilder: (context, index, width) => _buildTab(index, width),
            onReorder: _reorderTabs,
            onOpenTab: _pickAndOpen,
            onViewAllTabs: _showTabsDialog,
            externalGap: _externalTabDragGap,
            insertionIndex: coordinator?.insertionIndexFor(windowHandle),
          ),
        );
    if (coordinator == null) return buildStrip();
    return ListenableBuilder(
      listenable: coordinator,
      builder: (context, _) => buildStrip(),
    );
  }

  Widget _buildTab(int index, double width) {
    final tab = _tabs[index];
    final selected = index == _activeIndex;
    final scheme = Theme.of(context).colorScheme;
    // Like Chrome, drop the close button on inactive tabs once they get narrow
    // so the label keeps room; the active tab always keeps it.
    final showClose = selected || width >= documentTabCloseHideWidth;
    Widget label() {
      final text = MiddleEllipsisText(
        tab.title.isEmpty ? appL10n(context).editorUntitled : tab.title,
        hidePdfExtension: tab.title.isNotEmpty,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          color:
              selected ? scheme.onSecondaryContainer : scheme.onSurfaceVariant,
        ),
      );
      final session = tab.session;
      if (session == null) return text;
      return ListenableBuilder(
        listenable: session,
        builder: (context, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tab.isDirty)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 6),
                child: Icon(Icons.circle, size: 8, color: scheme.primary),
              ),
            Flexible(child: text),
          ],
        ),
      );
    }

    final chrome = AnimatedContainer(
      duration: documentTabResizeDuration,
      curve: Curves.linear,
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
      child: Material(
        color: selected
            ? scheme.secondaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            if (selected && _usesMobileShare && tab.session != null) {
              unawaited(_renameDocument(tab));
            } else {
              setState(() => _activeIndex = index);
              unawaited(_persistSession());
            }
          },
          onSecondaryTapUp: (details) =>
              _showTabMenu(index, details.globalPosition),
          child: Padding(
            padding:
                EdgeInsetsDirectional.only(start: 12, end: showClose ? 2 : 12),
            child: Row(
              mainAxisSize: MainAxisSize.max,
              children: [
                Expanded(child: label()),
                if (showClose)
                  IconButton(
                    key: ValueKey('tab-close-$index'),
                    icon: const Icon(Icons.close, size: 16),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 30,
                      minHeight: 30,
                    ),
                    tooltip: appL10n(context).editorCloseTab,
                    onPressed: () => _closeTab(index),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    // The process-wide drag owns editable tabs when this window participates
    // in the router. Placeholders keep the local reorder recognizer until their
    // bytes have materialized and can be handed to another window.
    final dragSource = _nativeTabDragging && tab.session != null
        ? _buildNativeTabDragSource(tab, chrome)
        : _TabDragStartListener(index: index, child: chrome);
    // The active document is already on screen, so its hover card carries
    // only the full file name the strip truncates.
    final hoverPreview = _TabHoverPreview(
      tab: tab,
      storedThumbnails: _recentThumbnails,
      titleOnly: selected,
      child: dragSource,
    );
    final coordinator = _registeredTabDragCoordinator;
    if (coordinator == null) {
      return KeyedSubtree(key: ValueKey(tab), child: hoverPreview);
    }
    return ListenableBuilder(
      key: ValueKey(tab),
      listenable: coordinator,
      builder: (context, child) {
        final logicalShift = _tabDragShift(index);
        final direction =
            Directionality.of(context) == TextDirection.rtl ? -1 : 1;
        return AnimatedSlide(
          offset: Offset(logicalShift * direction, 0),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: child,
        );
      },
      child: hoverPreview,
    );
  }

  Widget _buildNativeTabDragSource(DocumentTab tab, Widget child) {
    final coordinator = _registeredTabDragCoordinator!;
    return Draggable<String>(
      maxSimultaneousDrags: 1,
      data: 'dartpdf-tab',
      dragAnchorStrategy: childDragAnchorStrategy,
      feedback: ListenableBuilder(
        listenable: coordinator,
        builder: (feedbackContext, _) {
          final preview = coordinator.previewFor(tab);
          // Before the first native cursor poll returns the drag has only just
          // started on this strip, so paint the in-strip state by default.
          final overStrip = preview?.isOverTabStrip ?? true;
          final movingToAnotherWindow = overStrip &&
              preview?.targetWindowHandle != null &&
              preview!.targetWindowHandle != windowHandle;
          return _buildTabDragFeedback(
            feedbackContext,
            tab,
            overStrip: overStrip,
            movingToAnotherWindow: movingToAnotherWindow,
            key: ValueKey(overStrip
                ? 'tab-drag-feedback-over-strip'
                : 'tab-drag-feedback-detached'),
          );
        },
      ),
      childWhenDragging: Opacity(opacity: 0, child: child),
      onDragStarted: () {
        if (!containsTab(tab) || tab.session == null) return;
        final token =
            '$windowHandle:${_nextNativeTabDragToken++}:${identityHashCode(tab)}';
        final previous = _nativeTabDragTokens[tab];
        if (previous != null) coordinator.cancel(previous);
        _nativeTabDragTokens[tab] = token;
        coordinator.begin(
          this,
          tab,
          () => DocumentHandoff.fromTab(tab),
          token: token,
        );
        coordinator.update(token);
      },
      onDragUpdate: (_) {
        final token = _nativeTabDragTokens[tab];
        if (token != null) coordinator.update(token);
      },
      onDragEnd: (_) {
        final token = _nativeTabDragTokens.remove(tab);
        if (token == null) return;
        unawaited(
            coordinator.finish(token, userCancelled: false).then((result) {
          if (mounted && result == TabDragResult.failed) {
            _toast(appL10n(context).editorUnableToOpenNewWindow);
          }
        }));
      },
      child: child,
    );
  }

  Widget _buildTabDragFeedback(
    BuildContext feedbackContext,
    DocumentTab tab, {
    required bool overStrip,
    required bool movingToAnotherWindow,
    required Key key,
  }) {
    final scheme = Theme.of(feedbackContext).colorScheme;
    return Material(
      key: key,
      color: overStrip ? scheme.primaryContainer : scheme.tertiaryContainer,
      elevation: 8,
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: overStrip ? scheme.primary : scheme.tertiary,
          width: 2,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                overStrip
                    ? (movingToAnotherWindow
                        ? Icons.move_to_inbox_outlined
                        : Icons.reorder)
                    : Icons.open_in_new,
                size: 18,
                color: overStrip
                    ? scheme.onPrimaryContainer
                    : scheme.onTertiaryContainer,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MiddleEllipsisText(
                      tab.title,
                      hidePdfExtension: true,
                      style: TextStyle(
                        color: overStrip
                            ? scheme.onPrimaryContainer
                            : scheme.onTertiaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      overStrip
                          ? appL10n(feedbackContext).editorTabs
                          : appL10n(feedbackContext).editorMoveToNewWindow,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(feedbackContext)
                          .textTheme
                          .labelSmall
                          ?.copyWith(
                            color: overStrip
                                ? scheme.onPrimaryContainer
                                : scheme.onTertiaryContainer,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OpenErrorDocument extends StatelessWidget {
  const _OpenErrorDocument({required this.message, required this.onOpen});

  final String message;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.file_open_outlined, size: 48, color: scheme.error),
              const SizedBox(height: 16),
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.folder_open),
                label: Text(appL10n(context).editorOpenPdfNewTab),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OpeningDocument extends StatelessWidget {
  const _OpeningDocument({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Semantics(
        label: appL10n(context).editorOpeningDocumentSemantic,
        liveRegion: true,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              title.isEmpty
                  ? appL10n(context).editorOpeningPdf
                  : appL10n(context).editorOpeningTitle(pdfDisplayName(title)),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// The read-only first paint of a progressive open: a [PdfReader] over the
/// sparse document the ranged loader assembled, with a slim top progress bar
/// tracking the background full read. When that read lands the host swaps this
/// for a full [PdfEditorView] (see [EditorScreen._swapPreviewToDocument]), so
/// Save / Digitally sign appear only once the whole file is in hand.
class _ProgressivePreview extends StatelessWidget {
  const _ProgressivePreview({
    super.key,
    required this.tab,
    required this.preferences,
    required this.viewMode,
    required this.onAction,
    required this.pageRasterCachePolicy,
    required this.pageRasterWarmPolicy,
    required this.tileRasterBackend,
  });

  final DocumentTab tab;
  final PdfEditingPreferences preferences;
  final PdfViewModeHolder viewMode;
  final PdfActionHandler onAction;
  final PdfPageRasterCachePolicy pageRasterCachePolicy;
  final PdfPageRasterWarmPolicy pageRasterWarmPolicy;
  final PdfTileRasterBackend tileRasterBackend;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: PdfReader(
            bytes: tab.previewBytes!,
            documentId: tab.documentId,
            controller: tab.viewer,
            preferences: preferences,
            viewMode: viewMode,
            onAction: onAction,
            features: const PdfReaderFeatures(autoHideChrome: false),
            pageRasterCachePolicy: pageRasterCachePolicy,
            pageRasterWarmPolicy: pageRasterWarmPolicy,
            tileRasterBackend: tileRasterBackend,
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: ValueListenableBuilder<double>(
            valueListenable: tab.progress!,
            builder: (context, value, _) {
              // Hide the bar once the full read is essentially done - the swap
              // to the edit session is imminent.
              if (value >= 0.999) return const SizedBox.shrink();
              return Semantics(
                label: appL10n(context).editorLoadingFullDocument,
                value: '${(value * 100).round()}%',
                liveRegion: true,
                child: LinearProgressIndicator(
                  value: value == 0 ? null : value,
                  minHeight: 3,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The actions offered by a tab's right-click context menu.
enum _TabMenuAction {
  openFolder,
  moveToNewWindow,
  close,
  closeOthers,
  closeRight,
  closeAll,
  sortByName,
  sortByModified,
}

/// Shows a non-interactive card after a short hover over a desktop tab: the
/// page thumbnail and full file name for an inactive tab, just the full file
/// name for the active one ([titleOnly]). This uses a plain [OverlayEntry], not an OverlayPortal: the tab
/// is a reorderable-list item, and portals must not be reactivated from that
/// subtree while the list is laying out or moving its drag proxy.
class _TabHoverPreview extends StatefulWidget {
  const _TabHoverPreview({
    required this.tab,
    required this.titleOnly,
    required this.child,
    this.storedThumbnails,
  });

  final DocumentTab tab;
  final RecentThumbnailCache? storedThumbnails;
  final bool titleOnly;
  final Widget child;

  @override
  State<_TabHoverPreview> createState() => _TabHoverPreviewState();
}

class _TabHoverPreviewState extends State<_TabHoverPreview> {
  final _imageCache = _TabPreviewImageCache();
  Timer? _timer;
  OverlayEntry? _entry;
  bool _hovering = false;

  @override
  void didUpdateWidget(_TabHoverPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tab, widget.tab)) {
      _imageCache.clear();
    }
    if (!identical(oldWidget.tab, widget.tab) ||
        oldWidget.titleOnly != widget.titleOnly) {
      // Activating a tab swaps its card's shape; clicks already dismissed it.
      _hide();
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = Timer(_tabHoverPreviewDelay, _show);
  }

  void _show() {
    _timer = null;
    if (!mounted || !_hovering || _entry != null) return;
    final target = context.findRenderObject();
    final overlay = Overlay.of(context, rootOverlay: true);
    final overlayBox = overlay.context.findRenderObject();
    if (target is! RenderBox || overlayBox is! RenderBox) return;

    final origin = target.localToGlobal(Offset.zero, ancestor: overlayBox);
    final overlaySize = overlayBox.size;
    final width = math
        .min(
          _tabHoverPreviewWidth,
          math.max(0.0, overlaySize.width - 16),
        )
        .toDouble();
    final titleOnly = widget.titleOnly;
    final height = titleOnly
        ? null
        : math
            .min(
              _tabHoverPreviewHeight,
              math.max(0.0, overlaySize.height - 16),
            )
            .toDouble();
    if (width <= 0 || (height != null && height <= 0)) return;

    final maxLeft = math.max(8.0, overlaySize.width - width - 8);
    final left = (origin.dx + (target.size.width - width) / 2)
        .clamp(8.0, maxLeft)
        .toDouble();
    final below = origin.dy + target.size.height + 4;
    // The title-only card sizes to its text; the tab strip sits at the top of
    // the window, so it always has room below.
    final top = height == null || below + height <= overlaySize.height - 8
        ? below
        : math.max(8.0, origin.dy - height - 4);

    _entry = OverlayEntry(
      builder: (context) => Positioned(
        left: left,
        top: top,
        width: width,
        height: height,
        child: IgnorePointer(
          child: _DesktopTabPreviewCard(
            tab: widget.tab,
            titleOnly: titleOnly,
            imageCache: _imageCache,
            storedThumbnails: widget.storedThumbnails,
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
  }

  void _hide() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }

  @override
  void dispose() {
    _hide();
    _imageCache.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        _hovering = true;
        _schedule();
      },
      onExit: (_) {
        _hovering = false;
        _hide();
      },
      child: Listener(
        // A click may activate/close/reorder the tab or open its context menu.
        // Dismiss before any of those operations mutate the strip.
        onPointerDown: (_) => _hide(),
        child: widget.child,
      ),
    );
  }
}

class _DesktopTabPreviewCard extends StatelessWidget {
  const _DesktopTabPreviewCard({
    required this.tab,
    required this.imageCache,
    this.titleOnly = false,
    this.storedThumbnails,
  });

  final DocumentTab tab;
  final bool titleOnly;
  final _TabPreviewImageCache imageCache;
  final RecentThumbnailCache? storedThumbnails;

  @override
  Widget build(BuildContext context) {
    final listeners = <Listenable>[
      if (tab.session != null) tab.session!,
      if (tab.viewer != null) tab.viewer!,
    ];
    if (listeners.isEmpty) return _buildCard(context);
    return ListenableBuilder(
      listenable: Listenable.merge(listeners),
      builder: (context, _) => _buildCard(context),
    );
  }

  Widget _buildCard(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pageIndex = _tabPreviewPage(tab);
    return Material(
      key: const ValueKey('tab-hover-preview'),
      elevation: 10,
      shadowColor: scheme.shadow.withValues(alpha: 0.28),
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: scheme.surfaceTint,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
        child: Column(
          mainAxisSize: titleOnly ? MainAxisSize.min : MainAxisSize.max,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!titleOnly) ...[
              Expanded(
                child: _TabPreview(
                  tab: tab,
                  pageIndex: pageIndex,
                  imageCache: imageCache,
                  storedThumbnails: storedThumbnails,
                  previewKey: const ValueKey('tab-hover-preview-thumbnail'),
                  imageKey: const ValueKey('tab-hover-preview-image'),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tab.isDirty)
                  Padding(
                    // Centre the dot on the first line of the title.
                    padding: const EdgeInsetsDirectional.only(end: 6, top: 6),
                    child: Icon(Icons.circle, size: 8, color: scheme.primary),
                  ),
                Expanded(
                  // The strip truncates names, so the card spells the whole
                  // file name out, wrapping instead of eliding.
                  child: Text(
                    tab.title.isEmpty
                        ? appL10n(context).editorUntitled
                        : tab.title,
                    key: const ValueKey('tab-hover-preview-title'),
                    maxLines: titleOnly ? null : 6,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                if (tab.session != null && !titleOnly)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 8, top: 2),
                    child: Text(
                      appL10n(context).editorPageNumber(pageIndex + 1),
                      key: const ValueKey('tab-hover-preview-page'),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

int _tabPreviewPage(DocumentTab tab) {
  final session = tab.session;
  if (session == null || session.document.pageCount <= 0) return 0;
  return (tab.viewer?.currentPage ?? 0)
      .clamp(0, session.document.pageCount - 1)
      .toInt();
}

/// Starts a tab drag immediately for mouse pointers (the desktop expectation -
/// a mouse drag never means scrolling the strip) but only after a long press
/// for touch and stylus, so finger drags still scroll the tab strip. Plain
/// taps are unaffected: both recognizers claim the pointer only once it moves
/// past the slop.
class _TabDragStartListener extends ReorderableDragStartListener {
  const _TabDragStartListener({
    required super.index,
    required super.child,
  });

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (event) {
        // A right-click opens the tab context menu - never a drag-reorder.
        if (event.buttons == kSecondaryButton) return;
        SliverReorderableList.maybeOf(context)?.startItemDragReorder(
          index: index,
          event: event,
          recognizer: (event.kind == PointerDeviceKind.mouse
              ? ImmediateMultiDragGestureRecognizer(debugOwner: this)
              : DelayedMultiDragGestureRecognizer(debugOwner: this))
            ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context),
        );
      },
      child: child,
    );
  }
}

/// The translucent "drop a PDF here" scrim shown while a file is dragged over
/// the window.
/// How a drop should be handled when a document is already open.
enum _DropAction { open, insert }

class _DropOverlay extends StatelessWidget {
  const _DropOverlay({this.canInsert = false});

  /// Whether the drop can be inserted into the open document (vs. only
  /// opened in a new tab) - drives the hint text.
  final bool canInsert;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: Container(
        color: scheme.primary.withValues(alpha: 0.12),
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: scheme.primary, width: 2),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.file_download_outlined,
                  size: 40, color: scheme.primary),
              const SizedBox(height: 8),
              Text(canInsert
                  ? appL10n(context).editorDropToOpenOrInsert
                  : appL10n(context).editorDropToOpen),
            ],
          ),
        ),
      ),
    );
  }
}

class _MobileTabTile extends StatelessWidget {
  const _MobileTabTile({
    super.key,
    required this.tab,
    required this.selected,
    required this.onTap,
    required this.onClose,
    this.selection,
    this.onContextMenu,
    this.storedThumbnails,
  });

  final DocumentTab tab;
  final RecentThumbnailCache? storedThumbnails;

  /// Whether this is the active tab.
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;

  /// The overview's multi-select: while it is selecting a tap checks the tile
  /// instead of switching to it and a checkbox stands in for the close
  /// button; a long-press starts selecting with this tile checked.
  final DocumentTabTileSelection? selection;

  /// Opens the tab's context menu at the given global position (right-click on
  /// desktop, long-press on touch). Null disables the affordance.
  final void Function(Offset globalPosition)? onContextMenu;

  @override
  Widget build(BuildContext context) {
    final session = tab.session;
    if (session == null) return _build(context);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    return DocumentTabTile(
      key: key,
      title: tab.title,
      active: selected,
      dirty: tab.isDirty,
      preview: _TabPreview(
        tab: tab,
        pageIndex: 0,
        storedThumbnails: storedThumbnails,
        previewKey: const ValueKey('mobile-tab-preview'),
        imageKey: const ValueKey('mobile-tab-preview-image'),
      ),
      labels: _documentTabsLabels(context),
      selection: selection,
      onTap: onTap,
      onClose: onClose,
      onContextMenu: onContextMenu,
    );
  }
}

class _TabPreview extends StatelessWidget {
  const _TabPreview({
    required this.tab,
    required this.pageIndex,
    required this.previewKey,
    required this.imageKey,
    this.imageCache,
    this.storedThumbnails,
  });

  final DocumentTab tab;
  final int pageIndex;
  final Key previewKey;
  final Key imageKey;
  final _TabPreviewImageCache? imageCache;

  /// The device-persisted first-page thumbnails (shared with Recent files).
  /// A tab with no edit session yet - restored from the last session, or
  /// opened in a batch and not visited - paints its stored thumbnail instead
  /// of a generic icon; an open tab's live preview of page 1 is written back
  /// so the next launch has one.
  final RecentThumbnailCache? storedThumbnails;

  @override
  Widget build(BuildContext context) {
    final session = tab.session;
    final stored = storedThumbnails;
    final entry = stored == null ? null : _tabThumbnailEntry(tab);
    if (session != null) {
      final viewRotation = tab.viewer?.viewRotation ?? 0;
      // La rotazione data al disegno sostituisce quella propria della pagina:
      // si passa quella che il visore mostra davvero, cioe' la rotazione della
      // pagina piu' quella della vista.
      final rotation =
          ((session.pageAt(pageIndex).rotation + viewRotation) % 360 + 360) %
              360;
      final pageColor = session.preferences.pageColor;
      // Si salva solo quello che darebbe un disegno nuovo della prima pagina:
      // pagina 1, con la sua rotazione, su carta bianca con le annotazioni,
      // all'ultima versione salvata.
      final persist = entry != null &&
          pageIndex == 0 &&
          viewRotation % 360 == 0 &&
          pageColor.toARGB32() == 0xFFFFFFFF &&
          session.preferences.showAnnotations &&
          !tab.isDirty;
      return _TabDocumentPreview(
        controller: session,
        pageIndex: pageIndex,
        stamp: session.pageRenderStamp(pageIndex),
        pageColor: session.preferences.pageColor,
        showAnnotations: session.preferences.showAnnotations,
        rotation: rotation,
        previewKey: previewKey,
        imageKey: imageKey,
        imageCache: imageCache,
        onRendered: persist ? (thumb) => stored!.put(entry, thumb) : null,
      );
    }
    if (entry != null && !tab.isLoading) {
      return _TabStoredPreview(
        key: ValueKey(entry.id),
        thumbnails: stored!,
        entry: entry,
        bytes: tab.deferredBytes,
        previewKey: previewKey,
        imageKey: imageKey,
        placeholder: _placeholder(context),
      );
    }
    return _placeholder(context);
  }

  Widget _placeholder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = appL10n(context);
    final (icon, label) = tab.isLoading
        ? (Icons.hourglass_empty, l10n.editorPreviewOpening)
        : tab.error != null
            ? (Icons.error_outline, l10n.editorPreviewCouldNotOpen)
            : tab.isComparison
                ? (Icons.compare_arrows, l10n.editorPreviewComparison)
                : (Icons.picture_as_pdf_outlined, l10n.editorPreviewPdf);
    return DecoratedBox(
      key: previewKey,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (tab.isLoading)
              const SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else
              Icon(icon, size: 36, color: scheme.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(
              label,
              style: Theme.of(context)
                  .textTheme
                  .labelMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// The identity a tab's thumbnail is stored under on the device - the same
/// [RecentFile.id] its Recent files entry has, so the two share one image.
/// Null for tabs that are not a single document.
RecentFile? _tabThumbnailEntry(DocumentTab tab) {
  if (tab.isComparison || tab.error != null) return null;
  return RecentFile(
    title: tab.title,
    path: tab.originPath,
    cachePath: tab.cachePath,
    bookmark: tab.originBookmark,
    uri: tab.originUri,
    openedAt: 0,
  );
}

/// A not-yet-opened tab's first page, from the device thumbnail store (read
/// from disk, or rendered once off the UI thread from the tab's source and
/// then stored). Shows [placeholder] until it resolves, or if it can't.
class _TabStoredPreview extends StatefulWidget {
  const _TabStoredPreview({
    super.key,
    required this.thumbnails,
    required this.entry,
    required this.previewKey,
    required this.imageKey,
    required this.placeholder,
    this.bytes,
  });

  final RecentThumbnailCache thumbnails;
  final RecentFile entry;
  final Uint8List? bytes;
  final Key previewKey;
  final Key imageKey;
  final Widget placeholder;

  @override
  State<_TabStoredPreview> createState() => _TabStoredPreviewState();
}

class _TabStoredPreviewState extends State<_TabStoredPreview> {
  // Keyed by entry id, so a different document lands on a fresh state.
  late final Future<RecentThumbnail?> _thumbnail =
      widget.thumbnails.thumbnailFor(widget.entry, bytes: widget.bytes);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<RecentThumbnail?>(
      future: _thumbnail,
      builder: (context, snapshot) {
        final thumb = snapshot.data;
        if (thumb == null) return widget.placeholder;
        return Center(
          child: AspectRatio(
            aspectRatio: thumb.aspectRatio,
            child: DecoratedBox(
              key: widget.previewKey,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: scheme.outlineVariant),
                boxShadow: [
                  BoxShadow(
                    color: scheme.shadow.withValues(alpha: 0.08),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Image.memory(
                  thumb.pngBytes,
                  key: widget.imageKey,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TabPreviewImageCache {
  Object? _key;
  ui.Image? _image;
  bool _disposed = false;

  ui.Image? claim(Object key) {
    if (_disposed || _key != key) return null;
    return _image?.clone();
  }

  void store(Object key, ui.Image image) {
    if (_disposed) {
      image.dispose();
      return;
    }
    _image?.dispose();
    _key = key;
    _image = image;
  }

  void clear() {
    _image?.dispose();
    _image = null;
    _key = null;
  }

  void dispose() {
    _disposed = true;
    clear();
  }
}

class _TabDocumentPreview extends StatefulWidget {
  const _TabDocumentPreview({
    required this.controller,
    required this.pageIndex,
    required this.stamp,
    required this.pageColor,
    required this.showAnnotations,
    required this.rotation,
    required this.previewKey,
    required this.imageKey,
    this.imageCache,
    this.onRendered,
  });

  final PdfEditingController controller;
  final int pageIndex;
  final int stamp;
  final Color pageColor;
  final bool showAnnotations;
  final int? rotation;
  final Key previewKey;
  final Key imageKey;
  final _TabPreviewImageCache? imageCache;

  /// Receives each finished render as a PNG thumbnail, for the device store.
  final void Function(RecentThumbnail thumb)? onRendered;

  @override
  State<_TabDocumentPreview> createState() => _TabDocumentPreviewState();
}

class _TabDocumentPreviewState extends State<_TabDocumentPreview> {
  ui.Image? _image;
  Object? _pendingKey;
  Object? _imageKey;
  bool _deferredFrameScheduled = false;

  Object get _key => (
        widget.controller,
        widget.pageIndex,
        widget.stamp,
        widget.pageColor.toARGB32(),
        widget.showAnnotations,
        widget.rotation,
      );

  @override
  void didUpdateWidget(_TabDocumentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller) ||
        oldWidget.pageIndex != widget.pageIndex ||
        oldWidget.stamp != widget.stamp ||
        oldWidget.pageColor != widget.pageColor ||
        oldWidget.showAnnotations != widget.showAnnotations ||
        oldWidget.rotation != widget.rotation) {
      _image?.dispose();
      _image = null;
      _imageKey = null;
      _pendingKey = null;
    }
  }

  @override
  void dispose() {
    _pendingKey = null;
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  Future<void> _render(Object key, double pixelRatio) async {
    _pendingKey = key;
    try {
      final page = widget.controller.pageAt(widget.pageIndex);
      final size = PdfPageRenderer.pageSize(page, rotation: widget.rotation);
      if (size.width <= 0 || size.height <= 0) return;
      final ratio = (150 * pixelRatio / size.width).clamp(0.08, 0.5);
      final image = await PdfPageRenderer.renderImage(
        page,
        pixelRatio: ratio,
        pageColor: widget.pageColor,
        annotations: widget.showAnnotations,
        rotation: widget.rotation,
      );
      if (!mounted || _pendingKey != key) {
        image.dispose();
        return;
      }
      final onRendered = widget.onRendered;
      if (onRendered != null) {
        unawaited(_persist(image.clone(), size, onRendered));
      }
      final cache = widget.imageCache;
      final ui.Image shown;
      if (cache == null) {
        shown = image;
      } else {
        cache.store(key, image);
        final cached = cache.claim(key);
        if (cached == null) return;
        shown = cached;
      }
      setState(() {
        _image?.dispose();
        _image = shown;
        _imageKey = key;
        _pendingKey = null;
      });
    } catch (_) {
      if (mounted && _pendingKey == key) _pendingKey = null;
    }
  }

  static Future<void> _persist(ui.Image image, Size size,
      void Function(RecentThumbnail thumb) onRendered) async {
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      onRendered(RecentThumbnail(
        pngBytes:
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        aspectRatio: size.width / size.height,
      ));
    } catch (_) {
      // Persisting is an optimization for the next launch; never surface it.
    } finally {
      image.dispose();
    }
  }

  void _retryAfterDeferredFrame() {
    if (_deferredFrameScheduled) return;
    _deferredFrameScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _deferredFrameScheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final key = _key;
    if (_imageKey != key) {
      final cached = widget.imageCache?.claim(key);
      if (cached != null) {
        _image?.dispose();
        _image = cached;
        _imageKey = key;
        _pendingKey = null;
      }
    }
    if (_imageKey != key && _pendingKey != key) {
      // Flutter recommends deferring image decoding during fast scrolling.
      // PDF thumbnail generation is substantially heavier than decoding, so
      // obey the same signal and retry once the scroll begins to settle.
      if (Scrollable.recommendDeferredLoadingForContext(context)) {
        _retryAfterDeferredFrame();
      } else {
        unawaited(_render(key, MediaQuery.devicePixelRatioOf(context)));
      }
    }
    final page = widget.controller.pageAt(widget.pageIndex);
    final pageSize = PdfPageRenderer.pageSize(
      page,
      rotation: widget.rotation,
    );
    final aspectRatio = pageSize.width > 0 && pageSize.height > 0
        ? pageSize.width / pageSize.height
        : 1.0;
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: AspectRatio(
        aspectRatio: aspectRatio,
        child: DecoratedBox(
          key: widget.previewKey,
          decoration: BoxDecoration(
            color: widget.pageColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: scheme.shadow.withValues(alpha: 0.08),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(7),
            child: _image == null
                ? const SizedBox.expand()
                : RawImage(
                    key: widget.imageKey,
                    image: _image,
                    fit: BoxFit.contain,
                  ),
          ),
        ),
      ),
    );
  }
}

/// One plain row of the app menu: what it says, what it runs, and the state
/// that decides whether it can run at all.
///
/// The menu and the command palette are both built from these, which is what
/// keeps them in step.
class _MenuAction {
  const _MenuAction({
    required this.id,
    required this.icon,
    required this.title,
    required this.run,
    this.shortcut,
    this.searchTerms = const [],
    this.enabled = true,
    this.requiresDocument = false,
    this.hiddenWhenReadOnly = false,
    this.unavailableReason,
    this.sheet = _SheetPlacement.hidden,
    this.sheetTitle,
  });

  /// Stable identity: also the menu row's key (`menu-<id>`).
  final String id;
  final IconData icon;
  final String title;
  final VoidCallback run;
  final String? shortcut;
  final List<String> searchTerms;

  /// False for an action that is present but momentarily unavailable (a
  /// signature already in flight).
  final bool enabled;

  /// Needs an open document. The menu hides these without one; the palette
  /// lists them dimmed.
  final bool requiresDocument;

  /// Edits the document, so it goes away in read-only mode.
  final bool hiddenWhenReadOnly;

  /// Non null when the action cannot work here (this system, this document).
  /// The action is still listed - so the menu composer shows the same voci on
  /// every device - but it is off, and the menu hides it like any other voce
  /// that does not apply now.
  final String? unavailableReason;

  /// Where the action goes: only [_SheetPlacement.formData] still matters,
  /// it folds into the form-data submenu.
  final _SheetPlacement sheet;

  /// The short label under a [_SheetPlacement.primary] button ("Print"
  /// rather than "Print…").
  final String? sheetTitle;
}

/// Where an action sits in the phone app menu sheet.
enum _SheetPlacement {
  /// Behind the New button.
  create,

  /// One of the large buttons, in list order after New.
  primary,

  /// Folded under Export.
  export,

  /// Folded under More tools.
  moreTools,

  /// Folded under Form data and comments: the FDF/XFDF/XDP import and
  /// export actions. The desktop popup shows the same group as a submenu.
  formData,

  /// The rows at the foot of the sheet.
  app,

  /// Left out of the sheet; still in the palette.
  hidden,
}

/// The app's own part of the header: the app menu, the tabs (or title) and
/// the app actions.
typedef _AppBarContent = ({
  Widget leading,
  Widget? title,
  List<Widget> actions,
});

/// Una voce dell'elenco dei comandi con il posto che ha nel menu: la
/// macroarea ([area], "hidden" se nel menu e' gia' sotto un altro nome), il
/// blocco dentro la macroarea ([section]) e se si accende e si spegne
/// ([toggle]).
typedef _MenuEntry = ({
  AppCommand command,
  String area,
  String? section,
  bool toggle,
});

/// L'etichetta scura col nome del file, che compare all'apertura e poi sfuma.
class _TesoneTitlePill extends StatefulWidget {
  const _TesoneTitlePill({super.key, required this.title});

  final String title;

  @override
  State<_TesoneTitlePill> createState() => _TesoneTitlePillState();
}

class _TesoneTitlePillState extends State<_TesoneTitlePill> {
  bool _shown = true;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _shown = false);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        key: const ValueKey('tesone-title-pill'),
        opacity: _shown ? 1 : 0,
        duration: const Duration(milliseconds: 400),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xE6303030),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            widget.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
        ),
      ),
    );
  }
}

/// Il corpo della finestra di aggiornamento. Con piu' build da recuperare
/// elenca, per ognuna, cosa e' cambiato; poi, se ci sono le patch, quanto si
/// scarica per ogni passo. Senza lo storico mostra le note come prima.
class _UpdateDialogBody extends StatelessWidget {
  const _UpdateDialogBody({
    required this.headline,
    required this.summary,
    required this.details,
  });

  final String headline;

  /// Il testo delle note della release (cosa cambia dell'ultima build e tipo
  /// di aggiornamento).
  final String summary;
  final UpdateDetails? details;

  @override
  Widget build(BuildContext context) {
    final it = Localizations.localeOf(context).languageCode == 'it';
    final bold = Theme.of(context)
        .textTheme
        .titleMedium
        ?.copyWith(fontWeight: FontWeight.w700);
    final builds = details?.builds ?? const <BuildChanges>[];
    final steps = details?.steps ?? const <UpdateStep>[];
    // "Aggiornamento: patch, circa 0.5 MB": l'unica riga delle note che lo
    // storico per build non ha.
    final kindLine = summary
        .split('\n')
        .where((line) => line.startsWith('Aggiornamento:'))
        .join('\n');
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(headline),
          if (builds.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(it ? 'Cosa cambia:' : 'What changes:'),
            for (final build in builds) ...[
              const SizedBox(height: 6),
              Text('Build #${build.build}'),
              for (final change in build.changes) Text('- $change'),
            ],
            if (kindLine.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(kindLine),
            ],
          ] else if (summary.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(summary),
          ],
          if (steps.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(it ? 'Da scaricare' : 'To download', style: bold),
            const SizedBox(height: 6),
            for (final step in steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(child: Text(step.label)),
                    const SizedBox(width: 12),
                    Text(formatMegabytes(step.bytes)),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
