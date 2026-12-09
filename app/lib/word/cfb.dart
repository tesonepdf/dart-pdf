import 'dart:math' as math;
import 'dart:typed_data';

/// Contenitore OLE (CFB) dei file Office vecchi (.doc, .xls, .ppt): legge i
/// flussi per nome.
class Cfb {
  Cfb(this.b) {
    if (b.length < 512) throw const FormatException('file .doc non valido');
    sector = 1 << _u16(0x1E);
    mini = 1 << _u16(0x20);
    cutoff = _u32(0x38);
    final fat = <int>[];
    final difat = <int>[
      for (var i = 0; i < 109; i++) _u32(0x4C + i * 4),
    ];
    var next = _u32(0x44);
    final nDifat = _u32(0x48);
    for (var i = 0; i < nDifat && next < 0xFFFFFFF0; i++) {
      final off = _off(next);
      for (var j = 0; j < sector ~/ 4 - 1; j++) {
        difat.add(_u32(off + j * 4));
      }
      next = _u32(off + sector - 4);
    }
    for (final s in difat) {
      if (s >= 0xFFFFFFF0) continue;
      final off = _off(s);
      if (off + sector > b.length) continue;
      for (var j = 0; j < sector ~/ 4; j++) {
        fat.add(_u32(off + j * 4));
      }
    }
    this.fat = fat;
    final dir = _chain(_u32(0x30));
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      final len = dir[o + 0x40] | dir[o + 0x41] << 8;
      if (len < 2) continue;
      final name = String.fromCharCodes([
        for (var i = 0; i < len - 2; i += 2) dir[o + i] | dir[o + i + 1] << 8,
      ]);
      final type = dir[o + 0x42];
      final start = _rd32(dir, o + 0x74);
      final size = _rd32(dir, o + 0x78);
      entries[name] = (start: start, size: size);
      if (type == 5) root = (start: start, size: size);
    }
    final mf = _u32(0x3C);
    if (mf < 0xFFFFFFF0) {
      final m = _chain(mf);
      miniFat = [for (var i = 0; i + 4 <= m.length; i += 4) _rd32(m, i)];
    }
  }

  final Uint8List b;
  late final int sector;
  late final int mini;
  late final int cutoff;
  late final List<int> fat;
  List<int> miniFat = const [];
  final Map<String, ({int start, int size})> entries = {};
  ({int start, int size})? root;
  Uint8List? _miniStream;

  int _u16(int o) => b[o] | b[o + 1] << 8;
  int _u32(int o) => _rd32(b, o);
  static int _rd32(List<int> d, int o) =>
      (d[o] | d[o + 1] << 8 | d[o + 2] << 16 | d[o + 3] << 24) & 0xFFFFFFFF;
  int _off(int s) => (s + 1) * sector;

  Uint8List _chain(int start) {
    final out = BytesBuilder(copy: false);
    var s = start;
    for (var n = 0; s < 0xFFFFFFF0 && n < 4000000; n++) {
      final o = _off(s);
      if (o + sector > b.length) {
        if (o < b.length) out.add(b.sublist(o));
        break;
      }
      out.add(Uint8List.sublistView(b, o, o + sector));
      if (s >= fat.length) break;
      s = fat[s];
    }
    return out.takeBytes();
  }

  Uint8List? stream(String name) {
    final e = entries[name];
    if (e == null) return null;
    if (e.size < cutoff) {
      _miniStream ??= root == null ? Uint8List(0) : _chain(root!.start);
      final ms = _miniStream!;
      final out = BytesBuilder(copy: false);
      var s = e.start;
      for (var n = 0; s < 0xFFFFFFF0 && n < 1000000; n++) {
        final o = s * mini;
        if (o + mini > ms.length) break;
        out.add(Uint8List.sublistView(ms, o, o + mini));
        if (s >= miniFat.length) break;
        s = miniFat[s];
      }
      final all = out.takeBytes();
      return Uint8List.sublistView(all, 0, math.min(e.size, all.length));
    }
    final all = _chain(e.start);
    return Uint8List.sublistView(all, 0, math.min(e.size, all.length));
  }
}
