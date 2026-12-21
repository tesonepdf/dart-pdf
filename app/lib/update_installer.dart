import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'update_platform.dart';
import 'update_platform_stub.dart'
    if (dart.library.io) 'update_platform_io.dart';
import 'windows_files.dart' show kWindowsFilesManifestName;

/// Thrown when the user cancels an in-progress update download.
class UpdateCancelledException implements Exception {
  const UpdateCancelledException();
  @override
  String toString() => 'Update cancelled';
}

/// Thrown when the download or apply step fails (HTTP error, truncated file,
/// write failure). Carries a short human-readable [message].
class UpdateInstallException implements Exception {
  const UpdateInstallException(this.message);
  final String message;
  @override
  String toString() => 'UpdateInstallException: $message';
}

/// What happened when an update was applied.
enum UpdateInstallOutcome {
  /// The running binary was replaced and the app is relaunching (Linux
  /// AppImage). In practice the process exits before this is observed.
  relaunching,

  /// The artifact was downloaded and handed to the OS installer (macOS /
  /// Windows). The app keeps running.
  handedOff,

  /// This platform/release has no in-app apply path; the caller should open
  /// the browser download instead.
  unsupported,
}

/// Downloads a newer release artifact and applies or hands it off to the OS.
///
/// This turns the update *checker* into an actual updater where it can be done
/// safely: the Linux AppImage is a single executable, so the new build is
/// downloaded, verified against the release's reported size, written next to
/// the running image, and atomically renamed over it before relaunching. On
/// macOS and Windows - where swapping a running, unsigned bundle is fragile -
/// the artifact is downloaded and handed to the OS installer instead of just
/// opening a browser tab. Android APKs are handed to Android's package
/// installer, which requires the user to confirm the installation.
///
/// The filesystem/process work goes through an injectable [UpdatePlatformOps]
/// and the download through an injectable [http.Client], so the whole flow is
/// unit-testable without touching the real disk or network.
class UpdateInstaller {
  UpdateInstaller({
    UpdatePlatformOps? ops,
    http.Client Function()? clientFactory,
  })  : _ops = ops ?? defaultUpdatePlatformOps(),
        _clientFactory = clientFactory ?? http.Client.new;

  final UpdatePlatformOps _ops;
  final http.Client Function() _clientFactory;

  /// Sale di uno ogni volta che un aggiornamento finisce di scaricarsi: chi
  /// mostra "pronta da installare" si ridisegna.
  static final ValueNotifier<int> readyChanges = ValueNotifier<int>(0);

  /// I download in corso, per file: un secondo richiesto sullo stesso file si
  /// aggancia a quello che c'e' gia' invece di scaricare due volte.
  static final Map<String, _ActiveDownload> _active = {};

  ResumableUpdateOps? get _resumable {
    final ops = _ops;
    return ops is ResumableUpdateOps ? ops as ResumableUpdateOps : null;
  }

  /// Il file dell'aggiornamento sul telefono. [version] (l'identita' della
  /// release) sta nel nome: un pezzo scaricato di una versione non si mescola
  /// mai con un'altra.
  Future<String> _artifactPath(String assetName, String? version) async {
    final safe = version?.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final name = (safe == null || safe.isEmpty) ? assetName : '$safe-$assetName';
    return _ops.joinPath(await _ops.downloadDirectory(), name);
  }

  /// Il percorso del file completo gia' scaricato, o null.
  Future<String?> _completeFile(
      String assetName, int? expectedSize, String? version) async {
    final resumable = _resumable;
    if (resumable == null || expectedSize == null || expectedSize <= 0) {
      return null;
    }
    final path = await _artifactPath(assetName, version);
    return await resumable.artifactSize(path) == expectedSize ? path : null;
  }

  /// Vero se l'aggiornamento completo e' gia' sul telefono, pronto da
  /// installare senza scaricare ancora.
  ///
  /// [fullIsCurrent] e' falso quando la release e' una patch: l'APK completo
  /// sulla release e' la base delle patch, di una build piu' vecchia, e non va
  /// mai considerato "gia' scaricato".
  Future<bool> isDownloaded({
    required String assetName,
    int? expectedSize,
    String? version,
    bool fullIsCurrent = true,
  }) async {
    if (!fullIsCurrent) return false;
    if (modeFor(assetName) != UpdateApplyMode.openArtifact) return false;
    return await _completeFile(assetName, expectedSize, version) != null;
  }

  /// Svuota la cartella dell'aggiornamento sul telefono: gli APK interi, i
  /// pezzi a meta' e i file delle patch. Serve quando un'installazione non e'
  /// andata a buon fine: si riparte da zero, da soli, senza chiedere all'utente
  /// di svuotare la cache. Solo Android (li' la cartella e' solo dell'app: sugli
  /// altri sistemi e' la cartella Download dell'utente e non si tocca). Torna
  /// quanti file ha tolto.
  Future<int> clearCache() async {
    final resumable = _resumable;
    if (resumable == null || _ops.platform != TargetPlatform.android) return 0;
    var removed = 0;
    try {
      final dir = await _ops.downloadDirectory();
      for (final path in await resumable.listArtifacts(dir)) {
        final lower = path.toLowerCase();
        if (lower.endsWith('.apk') ||
            lower.endsWith('.part') ||
            lower.endsWith('.dpat')) {
          await resumable.deleteArtifact(path);
          removed++;
        }
      }
    } catch (_) {
      // pulizia facoltativa: se non riesce, il download si riprova lo stesso
    }
    return removed;
  }

  /// Scarica da solo l'aggiornamento completo, senza installarlo, e lo tiene
  /// sul telefono. Se si interrompe (si cambia app, cade la rete) riprende da
  /// dove era arrivato. Alla fine sale [readyChanges].
  ///
  /// Dice se l'aggiornamento completo e' sul telefono (gia' c'era, o appena
  /// scaricato). `false` se non c'era nulla da scaricare su questa
  /// piattaforma o con questi dati: chi la chiama non deve annunciare che e'
  /// pronto.
  Future<bool> prefetch({
    required String url,
    required String assetName,
    required int? expectedSize,
    String? version,
    bool fullIsCurrent = true,
    void Function(int received, int? total)? onProgress,
  }) async {
    if (modeFor(assetName) != UpdateApplyMode.openArtifact ||
        _resumable == null ||
        expectedSize == null ||
        expectedSize <= 0) {
      return false;
    }
    if (!fullIsCurrent) {
      // Release a patch: l'APK completo e' piu' vecchio, non si scarica. Se una
      // versione precedente dell'app l'ha gia' messo sotto il nome di questa
      // release, si toglie: non deve passare per "gia' scaricato".
      try {
        final path = await _artifactPath(assetName, version);
        await _resumable!.deleteArtifact(path);
        await _resumable!.deleteArtifact('$path.part');
      } catch (_) {
        // pulizia facoltativa
      }
      return false;
    }
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    if (await _completeFile(assetName, expectedSize, version) != null) {
      return true;
    }
    await _downloadToFile(
      url: url,
      assetName: assetName,
      expectedSize: expectedSize,
      version: version,
      onProgress: onProgress,
    );
    readyChanges.value++;
    return true;
  }

  /// How [assetName] would be applied on the current platform, without
  /// downloading anything. [assetName] is the release artifact's file name
  /// (e.g. `dartpdf-linux-x86_64.AppImage`); null when the release exposes
  /// only its web page.
  UpdateApplyMode modeFor(String? assetName) {
    if (assetName == null || assetName.isEmpty) {
      return UpdateApplyMode.unsupported;
    }
    switch (_ops.platform) {
      case TargetPlatform.linux:
        // A clean, atomic self-replace is only possible when the running
        // process is an AppImage and the artifact is one too. A tarball
        // install has no single file to swap, so fall back to the browser.
        final isAppImage = assetName.toLowerCase().endsWith('.appimage');
        return (isAppImage && _ops.appImagePath != null)
            ? UpdateApplyMode.inPlaceRelaunch
            : UpdateApplyMode.unsupported;
      case TargetPlatform.macOS:
        return UpdateApplyMode.openArtifact;
      case TargetPlatform.windows:
        // The rolling Windows release lists its files: only the changed ones
        // are downloaded. Older releases keep the installer hand-off.
        return assetName == kWindowsFilesManifestName
            ? UpdateApplyMode.patchFiles
            : UpdateApplyMode.openArtifact;
      case TargetPlatform.android:
        return assetName.toLowerCase().endsWith('.apk')
            ? UpdateApplyMode.openArtifact
            : UpdateApplyMode.unsupported;
      default:
        return UpdateApplyMode.unsupported;
    }
  }

  /// Downloads [url] and applies it according to [modeFor]. [assetName] names
  /// the artifact; [expectedSize], when known, is checked against the number of
  /// bytes received so a truncated download is never written over the install.
  ///
  /// [onProgress] reports `(received, total)` bytes (total null until known).
  /// [isCancelled] is polled while streaming so a UI cancel button can abort
  /// (throwing [UpdateCancelledException]). [onApplying] fires once the download
  /// has landed and verified, just before the artifact is applied - the cue for
  /// a UI to switch from download progress to an "applying / restarting" state
  /// (the AppImage path relaunches immediately after).
  ///
  /// Returns [UpdateInstallOutcome.unsupported] without downloading when the
  /// platform has no apply path. Throws [UpdateInstallException] on failure.
  Future<UpdateInstallOutcome> downloadAndApply({
    required String url,
    required String assetName,
    int? expectedSize,
    String? version,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
    void Function()? onApplying,
  }) async {
    final mode = modeFor(assetName);
    // patchFiles has its own flow (windows_update_io.dart): no single artifact.
    if (mode == UpdateApplyMode.unsupported ||
        mode == UpdateApplyMode.patchFiles) {
      return UpdateInstallOutcome.unsupported;
    }

    // We are about to write (and, for the AppImage, execute) whatever comes
    // back, so refuse anything but a plain HTTPS URL. GitHub release assets are
    // always https; a non-https URL means something upstream is wrong.
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') {
      throw const UpdateInstallException(
          'Refusing to download an update over an insecure URL');
    }

    // Android: il file resta sul telefono. Se e' gia' tutto scaricato si
    // installa subito; se e' a meta' si riprende da dove era arrivato.
    if (mode == UpdateApplyMode.openArtifact &&
        _resumable != null &&
        expectedSize != null &&
        expectedSize > 0) {
      final path = await _completeFile(assetName, expectedSize, version) ??
          await _downloadToFile(
            url: url,
            assetName: assetName,
            expectedSize: expectedSize,
            version: version,
            onProgress: onProgress,
            isCancelled: isCancelled,
          );
      onApplying?.call();
      try {
        await _ops.openArtifact(path);
      } catch (e) {
        throw UpdateInstallException('Could not save the update: $e');
      }
      return UpdateInstallOutcome.handedOff;
    }

    final bytes = await _download(
      url,
      expectedSize: expectedSize,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );

    onApplying?.call();
    switch (mode) {
      case UpdateApplyMode.inPlaceRelaunch:
        await _applyInPlace(bytes);
        // relaunchAndExit terminates the process; unreachable in practice.
        return UpdateInstallOutcome.relaunching;
      case UpdateApplyMode.openArtifact:
        await _applyByHandoff(bytes, assetName);
        return UpdateInstallOutcome.handedOff;
      case UpdateApplyMode.patchFiles:
      case UpdateApplyMode.unsupported:
        return UpdateInstallOutcome.unsupported;
    }
  }

  /// Passa all'installazione di Android un APK gia' pronto (ricostruito con le
  /// patch, vedi patch_update_io.dart): Android chiede comunque la conferma.
  Future<void> handOffFile(String path) async {
    try {
      await _ops.openArtifact(path);
    } catch (e) {
      throw UpdateInstallException('Could not install the update: $e');
    }
  }

  Future<void> _applyInPlace(Uint8List bytes) async {
    final target = _ops.appImagePath;
    if (target == null) {
      throw const UpdateInstallException('The running app is not an AppImage');
    }
    // Stage the new image next to the target so the replace is a
    // same-filesystem atomic rename (a temp dir is often a different mount).
    final dir = _ops.parentDirectory(target);
    final staged = _ops.joinPath(dir, '.dartpdf-update.AppImage.part');
    try {
      await _ops.writeArtifact(staged, bytes, executable: true);
      await _ops.replaceInPlace(from: staged, to: target);
    } catch (e) {
      throw UpdateInstallException('Could not write the update: $e');
    }
    await _ops.relaunchAndExit(target);
  }

  Future<void> _applyByHandoff(Uint8List bytes, String assetName) async {
    try {
      final dir = await _ops.downloadDirectory();
      final path = _ops.joinPath(dir, assetName);
      await _ops.writeArtifact(path, bytes);
      await _ops.openArtifact(path);
    } catch (e) {
      throw UpdateInstallException('Could not save the update: $e');
    }
  }

  /// Scarica nel file `<nome>.part` (riprendendo da dove era arrivato) e a
  /// download finito e controllato lo rinomina. Restituisce il percorso del
  /// file completo. Un download gia' in corso sullo stesso file viene
  /// raggiunto, non ripetuto.
  Future<String> _downloadToFile({
    required String url,
    required String assetName,
    required int expectedSize,
    String? version,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final path = await _artifactPath(assetName, version);
    final running = _active[path];
    if (running != null) {
      if (onProgress != null) running.listeners.add(onProgress);
      await _waitFor(running.done, isCancelled);
      return path;
    }
    final job = _ActiveDownload();
    if (onProgress != null) job.listeners.add(onProgress);
    _active[path] = job;
    job.done = _runFileDownload(
      url: url,
      path: path,
      expectedSize: expectedSize,
      job: job,
      isCancelled: isCancelled,
    ).whenComplete(() => _active.remove(path));
    await job.done;
    return path;
  }

  /// Aspetta [done] ma si ferma se l'utente annulla (il download di chi
  /// l'ha avviato continua).
  Future<void> _waitFor(Future<void> done, bool Function()? isCancelled) async {
    var finished = false;
    Object? failure;
    unawaited(done.then((_) => finished = true, onError: (Object e) {
      finished = true;
      failure = e;
    }));
    while (!finished) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!finished && (isCancelled?.call() ?? false)) {
        throw const UpdateCancelledException();
      }
    }
    final error = failure;
    if (error != null) throw error;
  }

  Future<void> _runFileDownload({
    required String url,
    required String path,
    required int expectedSize,
    required _ActiveDownload job,
    bool Function()? isCancelled,
  }) async {
    final resumable = _resumable!;
    final part = '$path.part';
    const attempts = 5;
    for (var attempt = 1;; attempt++) {
      var have = await resumable.artifactSize(part) ?? 0;
      if (have > expectedSize) {
        await resumable.deleteArtifact(part);
        have = 0;
      }
      if (have == expectedSize) break;
      try {
        await _fetchInto(url, part, have, expectedSize, job, isCancelled);
        break;
      } on _TransientDownloadException catch (e) {
        // il pezzo gia' scaricato resta: al nuovo tentativo si riprende
        if (attempt >= attempts) throw UpdateInstallException(e.message);
        await Future<void>.delayed(Duration(seconds: 2 * attempt));
        if (isCancelled?.call() ?? false) {
          throw const UpdateCancelledException();
        }
      }
    }
    final size = await resumable.artifactSize(part);
    if (size != expectedSize) {
      await resumable.deleteArtifact(part);
      throw UpdateInstallException(
          'The download was incomplete (${size ?? 0} of $expectedSize bytes)');
    }
    try {
      await resumable.renameArtifact(part, path);
    } catch (e) {
      throw UpdateInstallException('Could not save the update: $e');
    }
    // via i file delle versioni vecchie: non si accumulano sul telefono
    try {
      final dir = _ops.parentDirectory(path);
      for (final other in await resumable.listArtifacts(dir)) {
        if (other != path &&
            (other.endsWith('.apk') || other.endsWith('.part'))) {
          await resumable.deleteArtifact(other);
        }
      }
    } catch (_) {
      // pulizia facoltativa
    }
  }

  Future<void> _fetchInto(
    String url,
    String part,
    int have,
    int expectedSize,
    _ActiveDownload job,
    bool Function()? isCancelled,
  ) async {
    final resumable = _resumable!;
    final client = _clientFactory();
    try {
      final request = http.Request('GET', Uri.parse(url));
      if (have > 0) request.headers['Range'] = 'bytes=$have-';
      final response = await client.send(request);
      if (response.statusCode >= 500) {
        throw _TransientDownloadException(
            'Download failed (HTTP ${response.statusCode})');
      }
      if (response.statusCode == 416) {
        // l'intervallo chiesto non esiste: si riparte da zero
        await resumable.deleteArtifact(part);
        throw _TransientDownloadException('Download failed (HTTP 416)');
      }
      if (response.statusCode != 200 && response.statusCode != 206) {
        throw UpdateInstallException(
            'Download failed (HTTP ${response.statusCode})');
      }
      if (response.statusCode == 200 && have > 0) {
        // il server ha rimandato tutto il file: si riscrive dall'inizio
        await resumable.deleteArtifact(part);
        have = 0;
      }
      var received = have;
      job.report(received, expectedSize);
      final buffer = BytesBuilder(copy: false);
      Future<void> flush() async {
        if (buffer.isEmpty) return;
        await resumable.appendArtifact(part, buffer.takeBytes());
      }

      await for (final chunk in response.stream) {
        if (isCancelled?.call() ?? false) {
          await flush();
          throw const UpdateCancelledException();
        }
        buffer.add(chunk);
        received += chunk.length;
        if (buffer.length >= 256 * 1024) await flush();
        job.report(received, expectedSize);
      }
      await flush();
    } on UpdateCancelledException {
      rethrow;
    } on UpdateInstallException {
      rethrow;
    } on _TransientDownloadException {
      rethrow;
    } catch (e) {
      throw _TransientDownloadException('Download failed: $e');
    } finally {
      client.close();
    }
  }

  /// Scarica con nuovi tentativi: GitHub risponde ogni tanto 5xx (es. 504)
  /// per un attimo e poi di nuovo 200. Si riprova solo per errori temporanei
  /// del server o di rete, mai per un annullamento o un errore 4xx.
  Future<Uint8List> _download(
    String url, {
    int? expectedSize,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    const attempts = 5;
    for (var attempt = 1;; attempt++) {
      try {
        return await _downloadOnce(url,
            expectedSize: expectedSize,
            onProgress: onProgress,
            isCancelled: isCancelled);
      } on _TransientDownloadException catch (e) {
        if (attempt >= attempts) throw UpdateInstallException(e.message);
        await Future<void>.delayed(Duration(seconds: 2 * attempt));
        if (isCancelled?.call() ?? false) {
          throw const UpdateCancelledException();
        }
      }
    }
  }

  Future<Uint8List> _downloadOnce(
    String url, {
    int? expectedSize,
    void Function(int received, int? total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final client = _clientFactory();
    try {
      final response = await client.send(http.Request('GET', Uri.parse(url)));
      if (response.statusCode >= 500) {
        throw _TransientDownloadException(
            'Download failed (HTTP ${response.statusCode})');
      }
      if (response.statusCode != 200) {
        throw UpdateInstallException('Download failed (HTTP '
            '${response.statusCode})');
      }
      final total = expectedSize ?? response.contentLength;
      final builder = BytesBuilder(copy: false);
      var received = 0;
      onProgress?.call(0, total);
      await for (final chunk in response.stream) {
        if (isCancelled?.call() ?? false) {
          throw const UpdateCancelledException();
        }
        builder.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      final bytes = builder.toBytes();
      if (bytes.isEmpty) {
        throw const UpdateInstallException('The download was empty');
      }
      if (expectedSize != null && bytes.length != expectedSize) {
        throw UpdateInstallException('The download was incomplete '
            '(${bytes.length} of $expectedSize bytes)');
      }
      return bytes;
    } on UpdateCancelledException {
      rethrow;
    } on UpdateInstallException {
      rethrow;
    } on _TransientDownloadException {
      rethrow;
    } catch (e) {
      throw _TransientDownloadException('Download failed: $e');
    } finally {
      client.close();
    }
  }
}

/// Errore temporaneo di download (server 5xx o rete): si riprova.
class _TransientDownloadException implements Exception {
  _TransientDownloadException(this.message);
  final String message;
}

/// Un download di file in corso, con chi ne segue l'avanzamento.
class _ActiveDownload {
  final List<void Function(int received, int? total)> listeners = [];
  late Future<void> done;

  void report(int received, int? total) {
    for (final listener in List.of(listeners)) {
      listener(received, total);
    }
  }
}
