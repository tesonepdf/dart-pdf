import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Canale verso la parte nativa di macOS (`RenderDiagnostics.swift`).
const renderDiagnosticsChannel =
    MethodChannel('dev.milanko.dartpdf/render_diagnostics');

/// Cosa e' successo a una finestra che non disegna.
enum RenderWatchdogEventKind {
  /// Un fotogramma e' in attesa da troppo tempo.
  stalled,

  /// I fotogrammi sono ripartiti dopo un blocco segnalato.
  recovered,
}

@immutable
class RenderWatchdogEvent {
  const RenderWatchdogEvent(this.kind, this.duration);

  final RenderWatchdogEventKind kind;

  /// Quanto e' durato il blocco (o da quanto dura).
  final Duration duration;
}

/// Cane da guardia dei fotogrammi: dice quando uno scheduler chiede un
/// fotogramma ([frameScheduled]) ma nessuno viene disegnato per [threshold].
///
/// Non tocca il motore: si alimenta da fuori con [frameDrawn] e [tick], cosi'
/// si prova senza finestre. Tiene conto dei tick saltati (il computer in
/// sospensione, l'app in secondo piano) per non scambiare una pausa per un blocco.
class RenderStallWatchdog {
  RenderStallWatchdog({
    this.threshold = const Duration(seconds: 5),
    this.tickInterval = const Duration(seconds: 1),
    this.minReportInterval = const Duration(seconds: 60),
  });

  /// Attesa oltre la quale un fotogramma richiesto e non disegnato e' un blocco.
  final Duration threshold;

  /// Ogni quanto si chiama [tick].
  final Duration tickInterval;

  /// Distanza minima fra due segnalazioni di blocco.
  final Duration minReportInterval;

  int _framesDrawn = 0;
  DateTime? _lastFrameAt;
  int _framesAtLastTick = 0;
  DateTime? _lastTickAt;
  DateTime? _pendingSince;
  DateTime? _reportedStallSince;
  DateTime? _lastReportAt;
  int _stallsReported = 0;

  int get framesDrawn => _framesDrawn;
  DateTime? get lastFrameAt => _lastFrameAt;
  int get stallsReported => _stallsReported;

  /// Da quando c'e' un fotogramma richiesto e non disegnato, se c'e'.
  DateTime? get pendingSince => _pendingSince;

  /// Vero fra la segnalazione di un blocco e la ripresa.
  bool get stalled => _reportedStallSince != null;

  /// Chiamato a ogni fotogramma disegnato.
  void frameDrawn(DateTime now) {
    _framesDrawn++;
    _lastFrameAt = now;
  }

  /// Un passo di controllo. Restituisce un evento solo quando comincia un
  /// blocco o quando finisce.
  RenderWatchdogEvent? tick({
    required DateTime now,
    required bool frameScheduled,
  }) {
    final previousTick = _lastTickAt;
    _lastTickAt = now;
    final progressed = _framesDrawn != _framesAtLastTick;
    _framesAtLastTick = _framesDrawn;

    if (progressed || !frameScheduled) {
      _pendingSince = null;
      final since = _reportedStallSince;
      if (since == null) return null;
      _reportedStallSince = null;
      return RenderWatchdogEvent(
        RenderWatchdogEventKind.recovered,
        _clamped(now.difference(since)),
      );
    }

    // Un salto fra due tick (sospensione, orologio cambiato) riparte da zero.
    final gap = previousTick == null ? Duration.zero : now.difference(previousTick);
    if (_pendingSince == null || gap < Duration.zero || gap > tickInterval * 3) {
      _pendingSince = now;
      return null;
    }
    if (_reportedStallSince != null) return null;
    final waiting = now.difference(_pendingSince!);
    if (waiting < threshold) return null;
    final lastReport = _lastReportAt;
    if (lastReport != null &&
        now.difference(lastReport) < minReportInterval &&
        !now.isBefore(lastReport)) {
      return null;
    }
    _lastReportAt = now;
    _reportedStallSince = _pendingSince;
    _stallsReported++;
    return RenderWatchdogEvent(RenderWatchdogEventKind.stalled, waiting);
  }

  static Duration _clamped(Duration d) => d.isNegative ? Duration.zero : d;
}

/// La meta' Dart della diagnostica del disegno, solo macOS: conta i
/// fotogrammi, controlla ogni secondo che uno richiesto venga disegnato, manda
/// al lato nativo un'istantanea quando non succede e gli chiede di rilegare i
/// display link; risponde alla richiesta `snapshot` di Aiuto > Dump Render State.
class RenderDiagnostics with WidgetsBindingObserver {
  RenderDiagnostics._({
    required this.channel,
    required this.watchdog,
    required this.rebindInterval,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final MethodChannel channel;
  final RenderStallWatchdog watchdog;

  /// Ogni quanto un blocco non risolto chiede un'altra rilegatura: una fatta
  /// mentre CoreVideo rifiuta ancora lo schermo lega a un link che non scatta.
  final Duration rebindInterval;
  final DateTime Function() _clock;

  late final DateTime _installedAt;
  Timer? _timer;
  bool _rerequestedThisStall = false;
  int _rebindsThisStall = 0;
  DateTime? _lastRebindAt;
  final List<_RenderEvent> _events = [];
  static const _maxEvents = 16;

  static RenderDiagnostics? _instance;

  static RenderDiagnostics? get instance => _instance;

  /// Si installa solo su macOS; altrove non fa niente.
  static void installIfSupported() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) return;
    install();
  }

  @visibleForTesting
  static RenderDiagnostics install({
    MethodChannel channel = renderDiagnosticsChannel,
    RenderStallWatchdog? watchdog,
    Duration rebindInterval = const Duration(seconds: 30),
    DateTime Function()? clock,
    bool startTimer = true,
  }) {
    final existing = _instance;
    if (existing != null) return existing;
    final diagnostics = RenderDiagnostics._(
      channel: channel,
      watchdog: watchdog ?? RenderStallWatchdog(),
      rebindInterval: rebindInterval,
      clock: clock,
    );
    _instance = diagnostics;
    diagnostics._start(startTimer: startTimer);
    return diagnostics;
  }

  @visibleForTesting
  static void uninstall() {
    final diagnostics = _instance;
    if (diagnostics == null) return;
    _instance = null;
    diagnostics._timer?.cancel();
    WidgetsBinding.instance.removeObserver(diagnostics);
    diagnostics.channel.setMethodCallHandler(null);
    // Un callback persistente di fotogramma non si toglie: controlla _instance.
  }

  void _start({required bool startTimer}) {
    _installedAt = _clock();
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    binding.addPersistentFrameCallback(_onFrame);
    channel.setMethodCallHandler(_handleCall);
    if (startTimer) {
      _timer = Timer.periodic(watchdog.tickInterval, (_) => checkNow());
    }
  }

  void _onFrame(Duration _) {
    if (!identical(_instance, this)) return;
    watchdog.frameDrawn(_clock());
  }

  Future<Object?> _handleCall(MethodCall call) async {
    switch (call.method) {
      case 'snapshot':
        final args = call.arguments;
        final reason = args is Map ? args['reason'] as String? : null;
        if (reason != null) _record('native:$reason');
        return snapshot();
      default:
        throw MissingPluginException('${call.method} non e\' implementato');
    }
  }

  /// Un passo del cane da guardia: segnala un blocco o una ripresa al lato
  /// nativo e, finche' un blocco segnalato dura, chiede di rilegare i link.
  @visibleForTesting
  void checkNow() {
    final now = _clock();
    final event = watchdog.tick(
      now: now,
      frameScheduled: SchedulerBinding.instance.hasScheduledFrame,
    );
    if (event == null) {
      final last = _lastRebindAt;
      if (watchdog.stalled &&
          last != null &&
          (now.difference(last) >= rebindInterval || now.isBefore(last))) {
        _rebind(now, 'frame-stall-retry');
      }
      return;
    }
    switch (event.kind) {
      case RenderWatchdogEventKind.stalled:
        _record('stall');
        unawaited(report('frame-stall'));
        // Si richiede il fotogramma al motore: `scheduleFrame` del binding non
        // fa niente se `hasScheduledFrame` e' gia' vero, che e' proprio lo stato
        // lasciato da una richiesta di vsync persa. Il motore la scarta anche
        // lui se la sua e' ancora in attesa, quindi si ricostruiscono anche i
        // display link a cui puo' essere appesa.
        _rerequestedThisStall = true;
        SchedulerBinding.instance.platformDispatcher.scheduleFrame();
        _rebind(now, 'frame-stall');
      case RenderWatchdogEventKind.recovered:
        _record('recovered');
        unawaited(report('frame-stall-recovered', extra: {
          'stalledForMs': event.duration.inMilliseconds,
          'afterRerequest': _rerequestedThisStall,
          'displayLinkRebinds': _rebindsThisStall,
        }));
        _rerequestedThisStall = false;
        _rebindsThisStall = 0;
        _lastRebindAt = null;
    }
  }

  void _rebind(DateTime now, String reason) {
    _lastRebindAt = now;
    _rebindsThisStall++;
    _record('rebind:$reason');
    unawaited(rebindDisplayLinks(reason));
  }

  /// Chiede al lato nativo di rilegare il display link di ogni finestra
  /// Flutter. Restituisce quanti ne ha rilegati, o null senza la parte nativa.
  /// Non lancia mai.
  Future<int?> rebindDisplayLinks(String reason) async {
    try {
      return await channel.invokeMethod<int>(
        'rebindDisplayLinks',
        <String, Object?>{'reason': reason},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Manda un'istantanea al lato nativo, che la scrive nel log di sistema e nel
  /// file. Il registro e' un di piu': non lancia mai.
  Future<void> report(String reason, {Map<String, Object?>? extra}) async {
    try {
      await channel.invokeMethod<void>('report', <String, Object?>{
        'reason': reason,
        'dart': {...snapshot(), if (extra != null) ...extra},
      });
    } on MissingPluginException {
      // Eseguibile senza la parte nativa (test, altre piattaforme).
    } on PlatformException {
      // Il registro e' un di piu'.
    }
  }

  /// Stato del disegno lato Dart, adatto al JSON.
  Map<String, Object?> snapshot() {
    final now = _clock();
    final scheduler = SchedulerBinding.instance;
    final lastFrame = watchdog.lastFrameAt;
    final pending = watchdog.pendingSince;
    final dispatcher = scheduler.platformDispatcher;
    final renderViewIds = {
      for (final view in RendererBinding.instance.renderViews)
        view.flutterView.viewId,
    };
    return <String, Object?>{
      'uptimeMs': now.difference(_installedAt).inMilliseconds,
      'lifecycleState': ServicesBinding.instance.lifecycleState?.name,
      'framesEnabled': scheduler.framesEnabled,
      'hasScheduledFrame': scheduler.hasScheduledFrame,
      'schedulerPhase': scheduler.schedulerPhase.name,
      'transientCallbacks': scheduler.transientCallbackCount,
      'framesDrawn': watchdog.framesDrawn,
      'lastFrameAgoMs':
          lastFrame == null ? null : now.difference(lastFrame).inMilliseconds,
      'framePendingForMs':
          pending == null ? null : now.difference(pending).inMilliseconds,
      'stalled': watchdog.stalled,
      'stallsReported': watchdog.stallsReported,
      'displayLinkRebindsThisStall': _rebindsThisStall,
      'views': [
        for (final view in dispatcher.views)
          _viewSnapshot(view, hasRenderView: renderViewIds.contains(view.viewId)),
      ],
      'renderViewsWithoutPlatformView': [
        for (final id in renderViewIds)
          if (!dispatcher.views.any((view) => view.viewId == id)) id,
      ],
      'displays': [
        for (final display in dispatcher.displays)
          <String, Object?>{
            'id': display.id,
            'size': [display.size.width, display.size.height],
            'devicePixelRatio': display.devicePixelRatio,
            'refreshRate': display.refreshRate,
          },
      ],
      'events': [
        for (final event in _events)
          <String, Object?>{
            'what': event.what,
            'agoMs': now.difference(event.at).inMilliseconds,
            if (event.count > 1) 'count': event.count,
          },
      ],
    };
  }

  Map<String, Object?> _viewSnapshot(
    ui.FlutterView view, {
    required bool hasRenderView,
  }) {
    final result = <String, Object?>{
      'viewId': view.viewId,
      'physicalSize': [view.physicalSize.width, view.physicalSize.height],
      'devicePixelRatio': view.devicePixelRatio,
      'hasRenderView': hasRenderView,
    };
    try {
      // `FlutterView.display` cerca lo schermo per id: una vista rimasta su uno
      // schermo che il motore ha tolto lancia qui, ed e' gia' un risultato.
      final display = view.display;
      result['displayId'] = display.id;
      result['displayRefreshRate'] = display.refreshRate;
    } catch (error) {
      result['displayError'] = error.runtimeType.toString();
    }
    return result;
  }

  void _record(String what) {
    final now = _clock();
    if (_events.isNotEmpty && _events.last.what == what) {
      _events.last
        ..at = now
        ..count += 1;
      return;
    }
    _events.add(_RenderEvent(what, now));
    if (_events.length > _maxEvents) _events.removeAt(0);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _record('lifecycle:${state.name}');
  }

  @override
  void didChangeMetrics() {
    _record('metrics');
  }
}

class _RenderEvent {
  _RenderEvent(this.what, this.at);

  final String what;
  DateTime at;
  int count = 1;
}
