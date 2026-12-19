import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stitch_scope/app/test_patterns/sample_pattern_fixture.dart';
import 'package:stitch_scope/json/pattern_document_json_codec.dart';
import 'package:stitch_scope/infrastructure/fixtures/renderer_fixture_importer.dart';
import 'package:stitch_scope/presentation/screens/settings_screen.dart';

import '../../domain/in_memory_repositories.dart';

/// Verifies local folder imports through the Settings screen.
void main() {
  test('imports the local dragon fixture when it is present', () async {
    final folder = Directory('test/renderer/fixtures/local');
    if (!File('${folder.path}/rainbow-dragon-renderer.pattern.json')
        .existsSync()) {
      return;
    }
    final repository = InMemoryPatternDocumentRepository();
    final result = await RendererFixtureImporter(repository)
        .importDirectory(folder.path);
    expect(result.errors, isEmpty);
    final document = await repository.getById(
      'rainbow-dragon-renderer-fixture',
    );
    expect(document, isNotNull);
    expect(document!.grid.cells.length, 71700);
  });

  testWidgets('imports valid files and reports duplicates and invalid files', (
    tester,
  ) async {
    final folder = Directory.systemTemp.createTempSync('renderer-fixtures-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final repository = InMemoryPatternDocumentRepository();
    final sample = SamplePatternFixture.create();
    File('${folder.path}/sample.pattern.json')
        .writeAsStringSync(PatternDocumentJsonCodec.encode(sample));
    File('${folder.path}/bad.pattern.json').writeAsStringSync('invalid');
    File('${folder.path}/manifest.json').writeAsStringSync('{}');
    var reloads = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          patternDocuments: repository,
          onSamplePatternsLoaded: () => reloads++,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), folder.path);
    await tester.ensureVisible(
      find.byKey(const ValueKey('import-renderer-fixtures')),
    );
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('import-renderer-fixtures')));
      for (
        var i = 0;
        i < 100 && (await repository.listSummaries()).isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(await repository.getById(sample.id), isNotNull);
    expect(reloads, 1);
    expect(find.textContaining('bad.pattern.json'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('import-renderer-fixtures')));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('already in library: 1'), findsOneWidget);
    expect(reloads, 1);
  });
}
