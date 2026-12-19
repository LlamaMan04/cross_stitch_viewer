import 'dart:io';

import '../../domain/repositories.dart';
import '../../json/pattern_document_json_codec.dart';

/// Imports locally stored normalized patterns into the library.
class RendererFixtureImporter {
  /// Creates an importer using the application's pattern repository.
  const RendererFixtureImporter(this.repository);

  /// Repository receiving valid patterns.
  final PatternDocumentRepository repository;

  /// Imports matching files, preserving existing documents and reporting errors.
  Future<RendererFixtureImportResult> importDirectory(String path) async {
    final directory = Directory(path);
    if (!await directory.exists()) {
      throw FileSystemException('Folder does not exist', path);
    }
    final files = await directory
        .list(followLinks: false)
        .where(
          (entity) =>
              entity is File &&
              entity.path.toLowerCase().endsWith('.pattern.json'),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    var imported = 0;
    var skipped = 0;
    final errors = <String>[];
    for (final file in files) {
      try {
        final document = PatternDocumentJsonCodec.decode(
          await file.readAsString(),
        );
        if (await repository.getById(document.id) != null) {
          skipped++;
          continue;
        }
        await repository.save(document);
        imported++;
      } catch (error) {
        errors.add('${file.uri.pathSegments.last}: $error');
      }
    }
    return RendererFixtureImportResult(imported, skipped, files.length, errors);
  }
}

/// Summary of one folder import, including failures for individual files.
class RendererFixtureImportResult {
  /// Creates an import summary.
  const RendererFixtureImportResult(
    this.imported,
    this.skipped,
    this.found,
    this.errors,
  );

  /// Number of documents saved.
  final int imported;

  /// Number of documents already present in the library.
  final int skipped;

  /// Number of matching files found in the folder.
  final int found;

  /// File-specific errors encountered while importing.
  final List<String> errors;
}
