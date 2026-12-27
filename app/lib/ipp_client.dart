import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Un errore nel parlare con la stampante in rete (IPP).
class IppException implements Exception {
  IppException(this.message, {this.statusCode});

  final String message;

  /// Il codice di stato IPP della risposta, se la stampante ha risposto.
  final int? statusCode;

  @override
  String toString() => message;
}

/// I codici di operazione IPP che servono.
class IppOperation {
  const IppOperation._();

  static const printJob = 0x0002;
  static const cancelJob = 0x0008;
  static const getJobAttributes = 0x0009;
  static const getPrinterAttributes = 0x000B;
}

/// I tipi di valore IPP che servono (il primo byte di ogni attributo).
class IppTag {
  const IppTag._();

  static const operationAttributes = 0x01;
  static const jobAttributes = 0x02;
  static const endOfAttributes = 0x03;
  static const printerAttributes = 0x04;

  static const integer = 0x21;
  static const boolean = 0x22;
  static const enumeration = 0x23;
  static const textWithoutLanguage = 0x41;
  static const nameWithoutLanguage = 0x42;
  static const keyword = 0x44;
  static const uri = 0x45;
  static const charset = 0x47;
  static const naturalLanguage = 0x48;
  static const mimeMediaType = 0x49;
  static const beginCollection = 0x34;
  static const endCollection = 0x37;
}

/// Un attributo da scrivere in una richiesta: tipo, nome e uno o piu' valori
/// (testo, numeri interi o vero/falso, a seconda del tipo).
class IppAttr {
  const IppAttr(this.tag, this.name, this.values);

  final int tag;
  final String name;
  final List<Object> values;
}

/// Un gruppo di attributi di una risposta (`tag` 0x02 lavoro, 0x04 stampante).
class IppGroup {
  IppGroup(this.tag);

  final int tag;
  final Map<String, List<Object>> attributes = {};

  List<Object> values(String name) => attributes[name] ?? const [];

  String? text(String name) {
    final v = values(name);
    return v.isEmpty ? null : '${v.first}';
  }

  int? integer(String name) {
    final v = values(name);
    return v.isNotEmpty && v.first is int ? v.first as int : null;
  }

  List<String> texts(String name) => [for (final v in values(name)) '$v'];
}

/// Una risposta IPP: il codice di stato e i gruppi di attributi.
class IppResponse {
  IppResponse(this.statusCode, this.groups);

  final int statusCode;
  final List<IppGroup> groups;

  /// 0x0000-0x00FF sono tutti "riuscito" (anche con attributi cambiati).
  bool get ok => statusCode < 0x0100;

  IppGroup? group(int tag) {
    for (final g in groups) {
      if (g.tag == tag) return g;
    }
    return null;
  }
}

/// Scrive una richiesta IPP 1.1: [operationAttributes] (i primi due devono
/// essere charset e lingua), poi [jobAttributes] se ce ne sono, poi il
/// documento da stampare.
Uint8List encodeIppRequest({
  required int operation,
  required int requestId,
  required List<IppAttr> operationAttributes,
  List<IppAttr> jobAttributes = const [],
  Uint8List? document,
}) {
  final out = BytesBuilder();
  void u16(int v) {
    out.addByte((v >> 8) & 0xFF);
    out.addByte(v & 0xFF);
  }

  void u32(int v) {
    out.addByte((v >> 24) & 0xFF);
    out.addByte((v >> 16) & 0xFF);
    out.addByte((v >> 8) & 0xFF);
    out.addByte(v & 0xFF);
  }

  void writeAttrs(List<IppAttr> attrs) {
    for (final attr in attrs) {
      for (var i = 0; i < attr.values.length; i++) {
        out.addByte(attr.tag);
        final name = i == 0 ? utf8.encode(attr.name) : const <int>[];
        u16(name.length);
        out.add(name);
        final value = attr.values[i];
        final List<int> bytes;
        if (attr.tag == IppTag.integer || attr.tag == IppTag.enumeration) {
          final n = value as int;
          bytes = [
            (n >> 24) & 0xFF,
            (n >> 16) & 0xFF,
            (n >> 8) & 0xFF,
            n & 0xFF,
          ];
        } else if (attr.tag == IppTag.boolean) {
          bytes = [(value as bool) ? 1 : 0];
        } else {
          bytes = utf8.encode('$value');
        }
        u16(bytes.length);
        out.add(bytes);
      }
    }
  }

  out.addByte(1); // versione 1.1
  out.addByte(1);
  u16(operation);
  u32(requestId);
  out.addByte(IppTag.operationAttributes);
  writeAttrs(operationAttributes);
  if (jobAttributes.isNotEmpty) {
    out.addByte(IppTag.jobAttributes);
    writeAttrs(jobAttributes);
  }
  out.addByte(IppTag.endOfAttributes);
  if (document != null) out.add(document);
  return out.toBytes();
}

/// Legge una risposta IPP. Le raccolte (attributi dentro attributi, come
/// `media-col-database`) si saltano: non servono e fanno perdere il filo.
IppResponse decodeIppResponse(Uint8List data) {
  if (data.length < 8) throw IppException('Risposta della stampante troppo corta');
  final view = ByteData.sublistView(data);
  final status = view.getUint16(2);
  final groups = <IppGroup>[];
  IppGroup? group;
  String? lastName;
  var depth = 0;
  var pos = 8;
  while (pos < data.length) {
    final tag = data[pos++];
    if (tag == IppTag.endOfAttributes) break;
    if (tag <= 0x0F) {
      group = IppGroup(tag);
      groups.add(group);
      lastName = null;
      continue;
    }
    if (pos + 2 > data.length) break;
    final nameLength = view.getUint16(pos);
    pos += 2;
    if (pos + nameLength + 2 > data.length) break;
    final name =
        utf8.decode(data.sublist(pos, pos + nameLength), allowMalformed: true);
    pos += nameLength;
    final valueLength = view.getUint16(pos);
    pos += 2;
    if (pos + valueLength > data.length) break;
    final raw = data.sublist(pos, pos + valueLength);
    pos += valueLength;
    if (tag == IppTag.beginCollection) {
      if (depth == 0) lastName = null;
      depth++;
      continue;
    }
    if (tag == IppTag.endCollection) {
      if (depth > 0) depth--;
      continue;
    }
    if (depth > 0 || group == null) continue;
    final value = _decodeValue(tag, raw);
    if (nameLength == 0) {
      final key = lastName;
      if (key != null) group.attributes[key]!.add(value);
    } else {
      lastName = name;
      group.attributes.putIfAbsent(name, () => []).add(value);
    }
  }
  return IppResponse(status, groups);
}

Object _decodeValue(int tag, Uint8List raw) {
  if ((tag == IppTag.integer || tag == IppTag.enumeration) && raw.length == 4) {
    return ByteData.sublistView(raw).getInt32(0);
  }
  // risoluzione: x, y, unita' (3 = punti per pollice)
  if (tag == 0x32 && raw.length == 9) {
    final x = ByteData.sublistView(raw).getInt32(0);
    return raw[8] == 4 ? (x * 2.54).round() : x;
  }
  if (tag == IppTag.boolean) return raw.isNotEmpty && raw[0] != 0;
  return utf8.decode(raw, allowMalformed: true);
}

/// Com'e' la stampante adesso (risposta a "Get-Printer-Attributes").
class IppPrinterInfo {
  const IppPrinterInfo({
    this.name,
    this.model,
    this.state,
    this.stateReasons = const [],
    this.stateMessage,
    this.formats = const [],
    this.acceptingJobs,
    this.resolutions = const [],
    this.rasterTypes = const [],
    this.sheetBack,
  });

  final String? name;
  final String? model;

  /// 3 ferma, 4 sta stampando, 5 ferma (`printer-state`).
  final int? state;
  final List<String> stateReasons;
  final String? stateMessage;

  /// I tipi di file che la stampante accetta (`document-format-supported`).
  final List<String> formats;
  final bool? acceptingJobs;

  /// Per il PWG Raster: risoluzioni (dpi), tipi di colore e come vuole il
  /// retro del foglio.
  final List<int> resolutions;
  final List<String> rasterTypes;
  final String? sheetBack;

  bool get supportsPwg => formats.contains('image/pwg-raster');
  bool get supportsPdf => formats.contains('application/pdf');
  bool get supportsJpeg => formats.contains('image/jpeg');

  /// I motivi per cui la stampante non puo' stampare adesso: carta
  /// inceppata, vassoio vuoto, sportello aperto, toner finito, in pausa.
  /// I motivi "-warning" (per esempio carta quasi finita) non fermano.
  List<String> get blockingReasons => [
        for (final r in stateReasons)
          if (isBlockingReason(r)) r,
      ];

  static const _blocking = {
    'media-jam',
    'media-empty',
    'media-needed',
    'door-open',
    'cover-open',
    'interlock-open',
    'toner-empty',
    'marker-supply-empty',
    'output-area-full',
    'output-tray-missing',
    'input-tray-missing',
    'paused',
    'offline',
    'shutdown',
    'stopped',
    'stopping',
  };

  /// Vero se [reason] (per esempio `media-jam-error`) ferma la stampa.
  static bool isBlockingReason(String reason) {
    if (reason == 'none') return false;
    if (reason.endsWith('-warning') || reason.endsWith('-report')) return false;
    final base = reason.endsWith('-error')
        ? reason.substring(0, reason.length - '-error'.length)
        : reason;
    return _blocking.contains(base);
  }
}

/// Com'e' un lavoro di stampa (risposta a "Get-Job-Attributes").
class IppJobInfo {
  const IppJobInfo({this.state, this.reasons = const [], this.sheets});

  /// 3 in coda, 4 trattenuto, 5 in stampa, 6 fermo, 7 annullato, 8
  /// interrotto, 9 finito (`job-state`).
  final int? state;
  final List<String> reasons;

  /// I fogli gia' stampati, se la stampante lo dice.
  final int? sheets;

  bool get finished => state != null && state! >= 7;
  bool get completed => state == 9;

  String get stateName => switch (state) {
        3 => 'in coda',
        4 => 'trattenuto',
        5 => 'in stampa',
        6 => 'fermo',
        7 => 'annullato',
        8 => 'interrotto',
        9 => 'finito',
        _ => 'sconosciuto',
      };
}

/// Parla con una stampante in rete col protocollo IPP (quello di AirPrint e
/// Mopria): manda un lavoro e legge com'e' la stampante e com'e' il lavoro.
/// Va in HTTP semplice, sulla porta 631 se non si dice altro.
class IppClient {
  IppClient(
    this.printerUri, {
    http.Client? client,
    this.userName = 'DartPDF',
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  /// L'indirizzo della stampante, per esempio `ipp://192.168.1.50:631/ipp/print`.
  final Uri printerUri;
  final String userName;
  final Duration timeout;
  final http.Client _client;
  int _requestId = 0;

  /// Da quello che scrive l'utente (`192.168.1.50`, `192.168.1.50:631`,
  /// `ipp://nome.local/ipp/print`) all'indirizzo completo, o null se non
  /// e' un indirizzo.
  static Uri? parseAddress(String input) {
    var text = input.trim();
    if (text.isEmpty) return null;
    if (!text.contains('://')) text = 'ipp://$text';
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (!{'ipp', 'ipps', 'http', 'https'}.contains(uri.scheme)) return null;
    return uri.path.isEmpty || uri.path == '/'
        ? uri.replace(path: '/ipp/print')
        : uri;
  }

  Uri get _httpUri {
    final secure = printerUri.scheme == 'ipps' || printerUri.scheme == 'https';
    final port = printerUri.hasPort && printerUri.port != 0
        ? printerUri.port
        : (printerUri.scheme == 'http'
            ? 80
            : printerUri.scheme == 'https'
                ? 443
                : 631);
    return printerUri.replace(scheme: secure ? 'https' : 'http', port: port);
  }

  String get _printerUriText {
    final secure = printerUri.scheme == 'ipps' || printerUri.scheme == 'https';
    return printerUri
        .replace(scheme: secure ? 'ipps' : 'ipp', port: _httpUri.port)
        .toString();
  }

  List<IppAttr> _base() => [
        const IppAttr(IppTag.charset, 'attributes-charset', ['utf-8']),
        const IppAttr(
            IppTag.naturalLanguage, 'attributes-natural-language', ['it']),
        IppAttr(IppTag.uri, 'printer-uri', [_printerUriText]),
      ];

  Future<IppResponse> _send(
    int operation,
    List<IppAttr> attrs, {
    Uint8List? document,
    List<IppAttr> jobAttributes = const [],
  }) async {
    final body = encodeIppRequest(
      operation: operation,
      requestId: ++_requestId,
      operationAttributes: attrs,
      jobAttributes: jobAttributes,
      document: document,
    );
    final http.Response response;
    try {
      response = await _client
          .post(
            _httpUri,
            headers: const {'Content-Type': 'application/ipp'},
            body: body,
          )
          .timeout(timeout);
    } on TimeoutException {
      throw IppException('La stampante non risponde (${_httpUri.host})');
    } catch (e) {
      throw IppException('Non riesco a parlare con la stampante: $e');
    }
    if (response.statusCode != 200) {
      throw IppException('La stampante ha risposto HTTP ${response.statusCode}');
    }
    final decoded = decodeIppResponse(response.bodyBytes);
    if (!decoded.ok) {
      throw IppException(
          'La stampante ha rifiutato la richiesta (stato IPP 0x'
          '${decoded.statusCode.toRadixString(16)})',
          statusCode: decoded.statusCode);
    }
    return decoded;
  }

  /// Chiede alla stampante com'e': stato, motivi di blocco, tipi di file.
  Future<IppPrinterInfo> printerInfo() async {
    final response = await _send(IppOperation.getPrinterAttributes, [
      ..._base(),
      IppAttr(IppTag.nameWithoutLanguage, 'requesting-user-name', [userName]),
      const IppAttr(IppTag.keyword, 'requested-attributes', [
        'printer-name',
        'printer-make-and-model',
        'printer-state',
        'printer-state-reasons',
        'printer-state-message',
        'printer-is-accepting-jobs',
        'document-format-supported',
        'pwg-raster-document-resolution-supported',
        'pwg-raster-document-type-supported',
        'pwg-raster-document-sheet-back',
      ]),
    ]);
    final p = response.group(IppTag.printerAttributes);
    if (p == null) throw IppException('La stampante non ha detto come sta');
    final accepting = p.values('printer-is-accepting-jobs');
    return IppPrinterInfo(
      name: p.text('printer-name'),
      model: p.text('printer-make-and-model'),
      state: p.integer('printer-state'),
      stateReasons: p.texts('printer-state-reasons'),
      stateMessage: p.text('printer-state-message'),
      formats: p.texts('document-format-supported'),
      resolutions: [
        for (final v
            in p.values('pwg-raster-document-resolution-supported'))
          if (v is int) v,
      ],
      rasterTypes: p.texts('pwg-raster-document-type-supported'),
      sheetBack: p.text('pwg-raster-document-sheet-back'),
      acceptingJobs:
          accepting.isNotEmpty && accepting.first is bool
              ? accepting.first as bool
              : null,
    );
  }

  /// Manda [data] da stampare (nel tipo [format], per esempio
  /// `application/pdf`) e torna il numero del lavoro.
  Future<int> printJob(
    Uint8List data, {
    required String format,
    required String jobName,
    String? sides,
  }) async {
    final response = await _send(
      IppOperation.printJob,
      [
        ..._base(),
        IppAttr(IppTag.nameWithoutLanguage, 'requesting-user-name', [userName]),
        IppAttr(IppTag.nameWithoutLanguage, 'job-name', [jobName]),
        IppAttr(IppTag.mimeMediaType, 'document-format', [format]),
      ],
      document: data,
      jobAttributes: [
        if (sides != null) IppAttr(IppTag.keyword, 'sides', [sides]),
      ],
    );
    final id = response.group(IppTag.jobAttributes)?.integer('job-id');
    if (id == null) throw IppException('La stampante non ha dato il numero del lavoro');
    return id;
  }

  /// Chiede com'e' il lavoro [jobId].
  Future<IppJobInfo> jobInfo(int jobId) async {
    final response = await _send(IppOperation.getJobAttributes, [
      ..._base(),
      IppAttr(IppTag.integer, 'job-id', [jobId]),
      IppAttr(IppTag.nameWithoutLanguage, 'requesting-user-name', [userName]),
      const IppAttr(IppTag.keyword, 'requested-attributes', [
        'job-state',
        'job-state-reasons',
        'job-media-sheets-completed',
      ]),
    ]);
    final j = response.group(IppTag.jobAttributes);
    if (j == null) throw IppException('La stampante non ha detto com\'e\' il lavoro');
    return IppJobInfo(
      state: j.integer('job-state'),
      reasons: j.texts('job-state-reasons'),
      sheets: j.integer('job-media-sheets-completed'),
    );
  }

  /// Annulla il lavoro [jobId].
  Future<void> cancelJob(int jobId) async {
    await _send(IppOperation.cancelJob, [
      ..._base(),
      IppAttr(IppTag.integer, 'job-id', [jobId]),
      IppAttr(IppTag.nameWithoutLanguage, 'requesting-user-name', [userName]),
    ]);
  }

  void close() => _client.close();
}
