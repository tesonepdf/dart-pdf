import 'package:dart_pdf_editor/dart_pdf_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf_cos/pdf_cos.dart';
import 'package:pdf_document/pdf_document.dart';
import 'package:pdf_test_fixtures/pdf_test_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

void _square(PdfEditingController c, int page, String name, double at) {
  c.apply((e) => e.addSquare(page, PdfRect(at, at, at + 30, at + 30),
      name: name));
}

PdfAnnotationChange _upsert(PdfEditingController source, String name) {
  final found = source.findAnnotationByName(name)!;
  return PdfAnnotationChange(
    kind: PdfAnnotationChangeKind.created,
    pageIndex: found.$1,
    name: name,
    snapshot: PdfAnnotationSnapshot.capture(source.document, found.$2,
        keepName: true),
  );
}

PdfAnnotationChange _remove(String name) => PdfAnnotationChange(
      kind: PdfAnnotationChangeKind.removed,
      pageIndex: 0,
      name: name,
    );

/// What each page holds, in paint order, with reply and group links.
List<String> _state(PdfEditingController c) => [
      for (var page = 0; page < c.document.pageCount; page++)
        for (final a in c.document.page(page).annotations)
          [
            page,
            a.name,
            a.subtype,
            a.rect.left.round(),
            a.rect.bottom.round(),
            a.replyType,
            switch (c.document.cos.resolve(a.dict['IRT'])) {
              final CosDictionary d =>
                PdfAnnotation.fromDict(c.document, d).name,
              _ => null,
            },
          ].join(' '),
    ];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  PdfEditingController open(List<PdfAnnotationChange> seed) {
    final c = PdfEditingController(buildMultiPagePdf(3));
    addTearDown(c.dispose);
    for (final change in seed) {
      c.applyRemoteChange(change);
    }
    return c;
  }

  /// Applies [changes] one by one and as a batch and compares the result.
  void expectSame(
      List<PdfAnnotationChange> seed, List<PdfAnnotationChange> changes) {
    final oneByOne = open(seed);
    for (final change in changes) {
      oneByOne.applyRemoteChange(change);
    }
    final batch = open(seed);
    expect(batch.applyRemoteChanges(changes), isTrue);
    expect(_state(batch), _state(oneByOne));
  }

  test('a batch gives the same pages as applying one change at a time', () {
    final source = PdfEditingController(buildMultiPagePdf(3));
    addTearDown(source.dispose);
    _square(source, 0, 'a', 10);
    _square(source, 0, 'b', 60);
    _square(source, 1, 'c', 110);
    final a = _upsert(source, 'a');
    final b = _upsert(source, 'b');
    final c = _upsert(source, 'c');
    // 'a' moved to another page.
    source.apply((e) =>
        e.removeAnnotationByName('a'));
    _square(source, 2, 'a', 200);
    final movedA = _upsert(source, 'a');

    expectSame(const [], [a, b, c]);
    expectSame(const [], [a, b, movedA, _remove('b'), c]);
    expectSame([a, b, c], [movedA, _remove('c'), _remove('unknown'), b]);
    expectSame([a, b], [_remove('a'), a, _remove('a'), c]);
  });

  test('a batch keeps a group together when its leader is replaced', () {
    final source = PdfEditingController(buildMultiPagePdf(3));
    addTearDown(source.dispose);
    _square(source, 0, 'lead', 10);
    _square(source, 0, 'member', 60);
    _square(source, 1, 'other', 110);
    final seed = [_upsert(source, 'lead'), _upsert(source, 'member')];
    final changes = [_upsert(source, 'lead'), _upsert(source, 'other')];

    PdfEditingController grouped() {
      final c = open(seed);
      c.apply((e) => e.groupAnnotations(0, c.document.page(0).annotations));
      return c;
    }

    final oneByOne = grouped();
    for (final change in changes) {
      oneByOne.applyRemoteChange(change);
    }
    final batch = grouped()..applyRemoteChanges(changes);
    expect(_state(batch), _state(oneByOne));
  });

  test('a batch is one notification, seals undo and is not echoed', () async {
    final source = PdfEditingController(buildMultiPagePdf(3));
    addTearDown(source.dispose);
    for (var i = 0; i < 9; i++) {
      _square(source, i % 3, 'm$i', 10.0 + i * 40);
    }
    final changes = [for (var i = 0; i < 9; i++) _upsert(source, 'm$i')];

    final target = open(const []);
    final emitted = <List<PdfAnnotationChange>>[];
    final subscription = target.annotationChanges.listen(emitted.add);
    addTearDown(subscription.cancel);
    var notifications = 0;
    target.addListener(() => notifications++);

    expect(target.applyRemoteChanges(changes), isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(notifications, 1);
    expect(emitted, isEmpty);
    expect(target.canUndo, isFalse);

    _square(target, 0, 'local', 500);
    expect(target.canUndo, isTrue);
    target.undo();
    expect(target.findAnnotationByName('local'), isNull);
    expect(target.findAnnotationByName('m8'), isNotNull);
    expect(target.canUndo, isFalse);
  });

  test('a batch with nothing to do changes nothing', () {
    final target = open(const []);
    final before = target.bytes;
    expect(target.applyRemoteChanges([_remove('x'), _remove('y')]), isFalse);
    expect(identical(target.bytes, before), isTrue);
  });
}
