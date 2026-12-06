/// Every picture the client draws is announced to a screen reader.
///
/// A picture with no semantic label is skipped by a screen reader, so a person
/// who cannot see it never learns that a quality picture or a Signature is
/// there. Two tests pin what is announced for the pictures that carry content,
/// through the router against a faked wire; a third scans the source so a new
/// `Image.memory`/`Image.network`/`Image.asset` cannot be added without one.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/quality/issue_images_section.dart';

import 'harness.dart';

FakeWire _wire() => FakeWire(
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      orgUnits: {
        null: [orgUnitJson('10', 'Assembly')],
        '10': [orgUnitJson('11', 'Line 1', parentId: '10', unitType: 'line')],
      },
      quality: QualityWire(
        products: [productJson('40', 'PRD-1', 'Gearbox')],
        defectCodes: [
          defectCodeJson('41', 'DIM-OOT', 'Out of tolerance', defaultSeverity: 'major'),
        ],
        nonconformances: {
          '1': [
            nonconformanceJson(
              '701',
              'NC-HCM-2026-00001',
              severity: 'major',
              quantityAffected: 20,
              orgUnitId: '11',
              orgUnitName: 'Line 1',
            ),
          ],
        },
      ),
    );

Map<String, dynamic> _picture(String id, {String? caption}) => {
      'id': id,
      'contentType': 'image/png',
      'width': 800,
      'height': 600,
      'bytes': onePixelPng.length,
      'caption': caption,
      'createdAt': '2026-11-02T07:00:00.000Z',
    };

void main() {
  testWidgets('a quality picture is announced by its caption or its number', (tester) async {
    final handle = tester.ensureSemantics();
    final wire = _wire();
    wire.issueImages['nonconformance:701'] = [
      _picture('1', caption: 'Burr on the flange'),
      _picture('2'),
    ];
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 2600);
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: '/non-conformances/701',
    );

    expect(find.byKey(IssueImagesSection.tileKey('1')), findsOneWidget);
    expect(find.bySemanticsLabel('Burr on the flange'), findsWidgets);
    expect(find.bySemanticsLabel('Quality issue picture 2'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('a Signature image is announced as a signature', (tester) async {
    final handle = tester.ensureSemantics();
    final wire = FakeWire()..mySignature = onePixelPng;
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: '/me/signature',
    );

    expect(find.bySemanticsLabel('Your signature'), findsOneWidget);
    handle.dispose();
  });

  test('every Image in lib/ carries a semantic label or is excluded', () {
    final offenders = <String>[];
    final call = RegExp(r'Image\.(memory|network|asset)\(');
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final match in call.allMatches(source)) {
        var depth = 1;
        var i = match.end;
        while (i < source.length && depth > 0) {
          final c = source[i];
          if (c == '(') depth++;
          if (c == ')') depth--;
          i++;
        }
        final args = source.substring(match.end, i);
        if (!args.contains('semanticLabel:') && !args.contains('excludeFromSemantics:')) {
          final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
          offenders.add('${file.path}:$line');
        }
      }
    }
    expect(offenders, isEmpty, reason: 'Image without semanticLabel or excludeFromSemantics: $offenders');
  });
}
