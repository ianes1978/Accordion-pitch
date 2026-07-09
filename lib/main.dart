import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

import 'basic_pitch_interop.dart';
import 'score_view.dart';

void main() {
  registerScoreView();
  runApp(const AccordionPitchApp());
}

class AccordionPitchApp extends StatelessWidget {
  const AccordionPitchApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Accordion Pitch',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF6750A4),
        brightness: Brightness.light,
      ),
      home: const HomePage(),
    );
  }
}

enum _Status { idle, working, done, error }

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  _Status _status = _Status.idle;
  String? _fileName;
  String _message = '';
  double _progress = 0;
  int _tempo = 120;
  bool _showAdvanced = false;
  double _onsetThreshold = 0.5;
  double _frameThreshold = 0.3;
  int _minNoteLength = 11;

  ExtractResult? _result;

  Future<void> _pickAndExtract() async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['wav', 'mp3', 'ogg', 'flac', 'm4a', 'aac'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;

    final file = picked.files.single;
    final bytes = file.bytes;
    if (bytes == null) {
      setState(() {
        _status = _Status.error;
        _message = 'Impossibile leggere il file selezionato.';
      });
      return;
    }

    setState(() {
      _fileName = file.name;
      _status = _Status.working;
      _progress = 0;
      _message = 'Analisi dell\'audio in corso…';
      _result = null;
    });

    try {
      final result = await extractNotes(
        Uint8List.fromList(bytes),
        tempo: _tempo,
        onsetThreshold: _onsetThreshold,
        frameThreshold: _frameThreshold,
        minNoteLength: _minNoteLength,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );

      if (!mounted) return;
      setState(() {
        _result = result;
        _status = _Status.done;
        _message = '${result.noteCount} note rilevate '
            '(${result.durationSeconds.toStringAsFixed(1)} s).';
      });

      await renderScore(scoreElementId, result.musicXml);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _Status.error;
        _message = 'Errore durante l\'estrazione: $e';
      });
    }
  }

  void _downloadMidi() {
    final result = _result;
    if (result == null) return;
    final bytes = base64Decode(result.midiBase64);
    _downloadBytes(bytes, _outputName('mid'), 'audio/midi');
  }

  void _downloadMusicXml() {
    final result = _result;
    if (result == null) return;
    final bytes = Uint8List.fromList(utf8.encode(result.musicXml));
    _downloadBytes(bytes, _outputName('musicxml'), 'application/vnd.recordare.musicxml+xml');
  }

  void _downloadTaccuino() {
    final result = _result;
    if (result == null) return;
    final entries = jsonDecode(result.taccuinoEntriesJson) as List<dynamic>;
    final base = (_fileName ?? 'spartito').replaceAll(RegExp(r'\.[^.]+$'), '');
    // Oggetto "nudo" con entries: forma esplicitamente importabile dall'app.
    final song = <String, dynamic>{
      'name': base,
      'savedAt': DateTime.now().toIso8601String().split('.').first,
      'entries': entries,
    };
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(song)));
    _downloadBytes(bytes, _outputName('json'), 'application/json');
  }

  String _outputName(String ext) {
    final base = (_fileName ?? 'spartito').replaceAll(RegExp(r'\.[^.]+$'), '');
    return '$base.$ext';
  }

  void _downloadBytes(Uint8List bytes, String filename, String mime) {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: mime),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = filename;
    anchor.click();
    web.URL.revokeObjectURL(url);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _status == _Status.working;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.piano),
            SizedBox(width: 8),
            Text('Accordion Pitch'),
          ],
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 880),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Da un file audio allo spartito',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                'Carica un brano: le note vengono estratte nel browser con '
                'basic-pitch (TensorFlow.js) e trascritte in uno spartito.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 20),
              _controlsCard(theme, busy),
              const SizedBox(height: 16),
              if (_status != _Status.idle) _statusCard(theme),
              const SizedBox(height: 16),
              if (_status == _Status.done) _outputActions(),
              const SizedBox(height: 12),
              // La vista spartito resta montata così OSMD può disegnarci dentro.
              Visibility(
                visible: _status == _Status.done,
                maintainState: true,
                maintainAnimation: true,
                maintainSize: false,
                child: const SizedBox(height: 460, child: ScoreView()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _controlsCard(ThemeData theme, bool busy) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FilledButton.icon(
                  onPressed: busy ? null : _pickAndExtract,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Carica file audio'),
                ),
                const SizedBox(width: 12),
                if (_fileName != null)
                  Expanded(
                    child: Text(
                      _fileName!,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.speed, size: 20),
                const SizedBox(width: 8),
                Text('Tempo: $_tempo BPM'),
              ],
            ),
            Slider(
              value: _tempo.toDouble(),
              min: 40,
              max: 240,
              divisions: 200,
              label: '$_tempo BPM',
              onChanged: busy
                  ? null
                  : (v) => setState(() => _tempo = v.round()),
            ),
            TextButton.icon(
              onPressed: () => setState(() => _showAdvanced = !_showAdvanced),
              icon: Icon(_showAdvanced ? Icons.expand_less : Icons.expand_more),
              label: const Text('Impostazioni avanzate'),
            ),
            if (_showAdvanced) _advancedControls(busy),
          ],
        ),
      ),
    );
  }

  Widget _advancedControls(bool busy) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Soglia onset: ${_onsetThreshold.toStringAsFixed(2)}'),
        Slider(
          value: _onsetThreshold,
          min: 0.05,
          max: 0.95,
          divisions: 18,
          onChanged: busy
              ? null
              : (v) => setState(() => _onsetThreshold = v),
        ),
        Text('Soglia frame: ${_frameThreshold.toStringAsFixed(2)}'),
        Slider(
          value: _frameThreshold,
          min: 0.05,
          max: 0.95,
          divisions: 18,
          onChanged: busy
              ? null
              : (v) => setState(() => _frameThreshold = v),
        ),
        Text('Durata minima nota: $_minNoteLength frame'),
        Slider(
          value: _minNoteLength.toDouble(),
          min: 3,
          max: 30,
          divisions: 27,
          onChanged: busy
              ? null
              : (v) => setState(() => _minNoteLength = v.round()),
        ),
      ],
    );
  }

  Widget _statusCard(ThemeData theme) {
    final isError = _status == _Status.error;
    final color = isError ? theme.colorScheme.error : theme.colorScheme.primary;
    return Card(
      color: color.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            if (_status == _Status.working)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            else
              Icon(
                isError ? Icons.error_outline : Icons.check_circle_outline,
                color: color,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_message),
                  if (_status == _Status.working) ...[
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: _progress > 0 ? _progress : null,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _outputActions() {
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: _downloadMusicXml,
          icon: const Icon(Icons.description_outlined),
          label: const Text('Scarica MusicXML'),
        ),
        OutlinedButton.icon(
          onPressed: _downloadMidi,
          icon: const Icon(Icons.music_note_outlined),
          label: const Text('Scarica MIDI'),
        ),
        OutlinedButton.icon(
          onPressed: _downloadTaccuino,
          icon: const Icon(Icons.queue_music_outlined),
          label: const Text('Taccuino Fisarmonica (.json)'),
        ),
      ],
    );
  }
}
