import 'package:material_ui/material_ui.dart';

import 'dart:io';

import 'package:path/path.dart' as path;

import '../../domain/repositories.dart';
import '../../app/test_patterns/extra_large_sample_pattern_fixture.dart';
import '../../app/test_patterns/large_sample_pattern_fixture.dart';
import '../../app/test_patterns/sample_pattern_fixture.dart';
import '../../app/test_patterns/sparse_sample_pattern_fixture.dart';
import '../../infrastructure/fixtures/renderer_fixture_importer.dart';

/// Basic application settings and product information screen.
class SettingsScreen extends StatefulWidget {
  /// Creates the settings screen.
  const SettingsScreen({
    required this.patternDocuments,
    this.onSamplePatternsLoaded,
    super.key,
  });

  /// Repository receiving the explicitly requested sample pattern upserts.
  final PatternDocumentRepository patternDocuments;

  /// Notifies the navigation shell so its mounted library reloads.
  final VoidCallback? onSamplePatternsLoaded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Editable folder path for local normalized pattern files.
  late final TextEditingController _fixtureFolder = TextEditingController(
    text: path.absolute('test', 'renderer', 'fixtures', 'local'),
  );

  /// Whether a folder import is currently running.
  bool _isImportingFixtures = false;

  /// Most recent folder import outcome.
  String? _fixtureResult;

  /// Releases the folder field when this screen is removed.
  @override
  void dispose() {
    _fixtureFolder.dispose();
    super.dispose();
  }

  /// Adds all new pattern documents in the selected local folder.
  Future<void> _importFixtures() async {
    setState(() {
      _isImportingFixtures = true;
      _fixtureResult = null;
    });
    try {
      final result = await RendererFixtureImporter(widget.patternDocuments)
          .importDirectory(_fixtureFolder.text.trim());
      if (result.imported > 0) widget.onSamplePatternsLoaded?.call();
      if (!mounted) return;
      setState(() {
        _fixtureResult = result.found == 0
            ? 'No .pattern.json files found.'
            : 'Imported ${result.imported}; already in library: ${result.skipped}.';
        if (result.errors.isNotEmpty) {
          _fixtureResult = '$_fixtureResult\n${result.errors.join('\n')}';
        }
      });
    } on FileSystemException catch (error) {
      if (mounted) setState(() => _fixtureResult = error.message);
    } catch (error) {
      if (mounted) setState(() => _fixtureResult = 'Import failed: $error');
    } finally {
      if (mounted) setState(() => _isImportingFixtures = false);
    }
  }

  /// Whether built-in examples are being saved.
  bool _isLoadingSamples = false;

  /// Saves the built-in example documents.
  Future<void> _loadSamplePatterns() async {
    setState(() => _isLoadingSamples = true);
    try {
      for (final document in [
        SamplePatternFixture.create(),
        SparseSamplePatternFixture.create(),
        LargeSamplePatternFixture.create(),
        ExtraLargeSamplePatternFixture.create(),
      ]) {
        await widget.patternDocuments.save(document);
      }
      widget.onSamplePatternsLoaded?.call();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Sample patterns loaded.')),
        );
    } finally {
      if (mounted) setState(() => _isLoadingSamples = false);
    }
  }

  /// Builds the current settings list.
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          const ListTile(
            leading: Icon(Icons.info_outline),
            title: Text('About StitchScope'),
            subtitle: Text('A home for your cross-stitch patterns.'),
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome),
            title: const Text('Sample patterns'),
            subtitle: const Text(
              'Add the built-in sample patterns to your library.',
            ),
            trailing: FilledButton(
              key: const ValueKey('load-sample-patterns'),
              onPressed: _isLoadingSamples ? null : _loadSamplePatterns,
              child: _isLoadingSamples
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Load'),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Local renderer patterns'),
                const SizedBox(height: 8),
                TextField(
                  controller: _fixtureFolder,
                  decoration: const InputDecoration(
                    labelText: 'Pattern folder',
                    helperText:
                        'Imports .pattern.json files into your library.',
                  ),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const ValueKey('import-renderer-fixtures'),
                  onPressed: _isImportingFixtures ? null : _importFixtures,
                  child: Text(
                    _isImportingFixtures ? 'Importing…' : 'Import patterns',
                  ),
                ),
                if (_fixtureResult != null) ...[
                  const SizedBox(height: 8),
                  SelectableText(_fixtureResult!),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
