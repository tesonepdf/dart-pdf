import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf_document/pdf_document.dart';

import '../compression_worker.dart';
import 'compression_worker_protocol.dart';

PdfCompressionTask startCompressionTask(
  Uint8List bytes,
  PdfCompressionOptions options,
  Map<int, PdfCompressionRaster> lineArtRasters,
) =>
    _NativeCompressionTask(bytes, options, lineArtRasters);

class _NativeCompressionTask extends PdfCompressionTask {
  _NativeCompressionTask(
    Uint8List bytes,
    PdfCompressionOptions options,
    Map<int, PdfCompressionRaster> lineArtRasters,
  ) {
    _port.listen(_onMessage);
    unawaited(_start(bytes, options, lineArtRasters));
  }

  final _port = ReceivePort();
  final _result = Completer<PdfCompressionResult>();
  Isolate? _isolate;
  bool _hasStarted = false;

  @override
  Future<PdfCompressionResult> get result => _result.future;

  @override
  bool get hasStarted => _hasStarted;

  Future<void> _start(
    Uint8List bytes,
    PdfCompressionOptions options,
    Map<int, PdfCompressionRaster> lineArtRasters,
  ) async {
    try {
      final payloads = <Uint8List>[
        bytes,
        for (final raster in lineArtRasters.values) raster.jpegBytes,
      ];
      final isolate = await Isolate.spawn(
        _compress,
        (
          _port.sendPort,
          [
            for (final payload in payloads)
              TransferableTypedData.fromList([payload])
          ],
          compressionOptionsToJson(options, lineArtRasters: lineArtRasters),
        ),
        onError: _port.sendPort,
        onExit: _port.sendPort,
        errorsAreFatal: true,
        debugName: 'PDF size optimisation',
      );
      if (_result.isCompleted) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _onMessage(dynamic message) {
    if (_result.isCompleted) return;
    if (message == 'started') {
      _hasStarted = true;
      return;
    }
    try {
      if (message is List && message.first is TransferableTypedData) {
        final bytes =
            (message[0] as TransferableTypedData).materialize().asUint8List();
        final result = compressionResultFromJson(bytes, message[1] as String);
        _result.complete(result);
        _release();
      } else if (message is List && message.length == 2) {
        _fail(StateError(message[0].toString()),
            StackTrace.fromString(message[1].toString()));
      } else {
        _fail(StateError('The PDF optimisation worker stopped unexpectedly.'));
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
    _port.close();
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
  }

  @override
  void cancel() => _fail(const PdfCompressionCancelledException());
}

void _compress((SendPort, List<TransferableTypedData>, String) request) {
  try {
    final options = compressionOptionsFromJson(request.$3);
    final manifest = compressionRasterManifestFromJson(request.$3);
    if (request.$2.length != manifest.length + 1) {
      throw const FormatException('Line-art raster transfer count mismatch.');
    }
    final rasters = <int, PdfCompressionRaster>{};
    for (var index = 0; index < manifest.length; index++) {
      final item = manifest[index];
      rasters[item.page] = PdfCompressionRaster(
        width: item.width,
        height: item.height,
        jpegBytes: request.$2[index + 1].materialize().asUint8List(),
      );
    }
    final bytes = request.$2.first.materialize().asUint8List();
    request.$1.send('started');
    final result = PdfCompressor.optimize(PdfDocument.open(bytes),
        options: options, lineArtRasters: rasters);
    request.$1.send([
      TransferableTypedData.fromList([result.bytes]),
      compressionReportToJson(result),
    ]);
  } catch (error, stack) {
    request.$1.send([error.toString(), stack.toString()]);
  }
}
