import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart';
import 'package:web/web.dart' as web;

import '../compression_worker.dart';
import 'compression_worker_protocol.dart';
import 'render_worker.dart' show pdfRenderWorkerScriptUrl;

PdfCompressionTask startCompressionTask(
  Uint8List bytes,
  PdfCompressionOptions options,
  Map<int, PdfCompressionRaster> lineArtRasters,
) =>
    _WebCompressionTask(bytes, options, lineArtRasters);

PdfLineArtSurveyTask startLineArtSurveyTask(Uint8List bytes) =>
    _WebLineArtSurveyTask(bytes);

class _WebLineArtSurveyTask extends PdfLineArtSurveyTask {
  _WebLineArtSurveyTask(Uint8List bytes) : _bytes = bytes {
    try {
      final url = pdfRenderWorkerScriptUrl;
      if (url == null || url.isEmpty) {
        throw StateError('The PDF line-art worker is not configured.');
      }
      final worker = _worker = web.Worker(url.toJS);
      worker.onmessage = _onMessage.toJS;
      worker.onerror = ((web.Event event) {
        _fail(StateError('Could not load the PDF line-art worker. '
            'Reload the app and try again.'));
      }).toJS;
      worker.onmessageerror = ((web.MessageEvent event) {
        _fail(StateError('Could not read the PDF line-art survey result.'));
      }).toJS;
      _readyTimeout = Timer(const Duration(seconds: 30), () {
        _fail(StateError('The PDF line-art worker did not start. '
            'Reload the app and try again.'));
      });
      worker.postMessage(
          JSObject()..setProperty('kind'.toJS, 'compressionHello'.toJS));
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  Uint8List? _bytes;
  final _result = Completer<int>();
  web.Worker? _worker;
  Timer? _readyTimeout;
  bool _sent = false;
  bool _hasStarted = false;

  @override
  Future<int> get result => _result.future;

  @override
  bool get hasStarted => _hasStarted;

  void _onMessage(web.MessageEvent event) {
    if (_result.isCompleted) return;
    try {
      final data = event.data as JSObject;
      final kind = (data.getProperty('kind'.toJS) as JSString).toDart;
      if (kind == 'compressionReady' && !_sent) {
        final version =
            (data.getProperty('version'.toJS) as JSNumber?)?.toDartInt;
        if (version != compressionWorkerProtocolVersion) {
          throw StateError('The PDF line-art worker is out of date. '
              'Reload the app and try again.');
        }
        _readyTimeout?.cancel();
        _sent = true;
        final buffer = Uint8List.fromList(_bytes!).buffer.toJS;
        _bytes = null;
        _worker!.postMessage(
          JSObject()
            ..setProperty('kind'.toJS, 'lineArtSurvey'.toJS)
            ..setProperty('bytes'.toJS, buffer),
          <JSAny>[buffer].toJS,
        );
      } else if (kind == 'lineArtSurveyStarted') {
        _hasStarted = true;
      } else if (kind == 'lineArtSurveyResult') {
        final count =
            (data.getProperty('count'.toJS) as JSNumber).toDartInt;
        if (count < 0) {
          throw const FormatException('Invalid line-art survey count.');
        }
        _result.complete(count);
        _release();
      } else if (kind == 'lineArtSurveyError') {
        _fail(StateError(
            (data.getProperty('error'.toJS) as JSString).toDart));
      }
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _fail(Object error, [StackTrace? stack]) {
    if (_result.isCompleted) return;
    _result.completeError(error, stack);
    _release();
  }

  void _release() {
    _readyTimeout?.cancel();
    _readyTimeout = null;
    _worker?.terminate();
    _worker = null;
    _bytes = null;
  }

  @override
  void cancel() => _fail(const PdfCompressionCancelledException());
}

class _WebCompressionTask extends PdfCompressionTask {
  _WebCompressionTask(
    Uint8List bytes,
    PdfCompressionOptions options,
    Map<int, PdfCompressionRaster> lineArtRasters,
  )   : _bytes = bytes,
        _options = options,
        _lineArtRasters = lineArtRasters {
    try {
      final url = pdfRenderWorkerScriptUrl;
      if (url == null || url.isEmpty) {
        throw StateError('The PDF optimisation worker is not configured.');
      }
      final worker = _worker = web.Worker(url.toJS);
      worker.onmessage = _onMessage.toJS;
      worker.onerror = ((web.Event event) {
        _fail(StateError('Could not load the PDF optimisation worker. '
            'Reload the app and try again.'));
      }).toJS;
      worker.onmessageerror = ((web.MessageEvent event) {
        _fail(StateError('Could not read the PDF optimisation worker result.'));
      }).toJS;
      // An older cached render worker ignores the handshake. Never send work
      // until support is confirmed, or silently freeze the UI as a fallback.
      _readyTimeout = Timer(const Duration(seconds: 30), () {
        _fail(StateError('The PDF optimisation worker did not start. '
            'Reload the app and try again.'));
      });
      worker.postMessage(
          JSObject()..setProperty('kind'.toJS, 'compressionHello'.toJS));
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  Uint8List? _bytes;
  final PdfCompressionOptions _options;
  final Map<int, PdfCompressionRaster> _lineArtRasters;
  final _result = Completer<PdfCompressionResult>();
  web.Worker? _worker;
  Timer? _readyTimeout;
  bool _sent = false;
  bool _hasStarted = false;
  int _workerProtocolVersion = compressionWorkerProtocolVersion;

  @override
  Future<PdfCompressionResult> get result => _result.future;

  @override
  bool get hasStarted => _hasStarted;

  void _onMessage(web.MessageEvent event) {
    if (_result.isCompleted) return;
    try {
      final data = event.data as JSObject;
      final kind = (data.getProperty('kind'.toJS) as JSString).toDart;
      if (kind == 'compressionReady' && !_sent) {
        final version =
            (data.getProperty('version'.toJS) as JSNumber?)?.toDartInt;
        if (version == 1 &&
            _lineArtRasters.isEmpty &&
            !_options.rasterizeComplexLineArt &&
            !_options.convertScannedLineArt) {
          _workerProtocolVersion = 1;
        } else if (version == 2 && !_options.convertScannedLineArt) {
          _workerProtocolVersion = 2;
        } else if (version == 3 && !_options.convertScannedLineArt) {
          _workerProtocolVersion = 3;
        } else if (version != compressionWorkerProtocolVersion) {
          if (version == 1 && _options.rasterizeComplexLineArt) {
            throw StateError('This PDF compression worker cannot rasterize '
                'complex line art. Update the app bundle or leave this option '
                'off.');
          }
          if (version != null &&
              version < compressionWorkerProtocolVersion &&
              _options.convertScannedLineArt) {
            throw StateError('This PDF compression worker cannot convert '
                'scanned line art. Update the app bundle or leave this option '
                'off.');
          }
          throw StateError('The PDF optimisation worker is out of date. '
              'Reload the app and try again.');
        }
        _readyTimeout?.cancel();
        _sent = true;
        // Transfer our own exact copy: transferring the caller's backing
        // buffer would detach the open document's bytes in a JS build.
        final buffer = Uint8List.fromList(_bytes!).buffer.toJS;
        final rasterBuffers = <JSArrayBuffer>[
          for (final raster in _lineArtRasters.values)
            Uint8List.fromList(raster.jpegBytes).buffer.toJS,
        ];
        _bytes = null;
        final transfers = <JSAny>[buffer, ...rasterBuffers];
        _worker!.postMessage(
          JSObject()
            ..setProperty('kind'.toJS, 'compress'.toJS)
            ..setProperty('bytes'.toJS, buffer)
            ..setProperty('rasters'.toJS, rasterBuffers.toJS)
            ..setProperty(
                'options'.toJS,
                compressionOptionsToJson(_options,
                        lineArtRasters: _lineArtRasters,
                        protocolVersion: _workerProtocolVersion)
                    .toJS),
          transfers.toJS,
        );
      } else if (kind == 'compressionStarted') {
        _hasStarted = true;
      } else if (kind == 'compressionResult') {
        final bytes = (data.getProperty('bytes'.toJS) as JSArrayBuffer)
            .toDart
            .asUint8List();
        final report = (data.getProperty('report'.toJS) as JSString).toDart;
        _result.complete(compressionResultFromJson(bytes, report));
        _release();
      } else if (kind == 'compressionError') {
        _fail(StateError((data.getProperty('error'.toJS) as JSString).toDart));
      }
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _fail(Object error, [StackTrace? stack]) {
    if (_result.isCompleted) return;
    _result.completeError(error, stack);
    _release();
  }

  void _release() {
    _readyTimeout?.cancel();
    _readyTimeout = null;
    _worker?.terminate();
    _worker = null;
    _bytes = null;
  }

  @override
  void cancel() => _fail(const PdfCompressionCancelledException());
}
