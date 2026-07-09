import 'dart:js_interop';
import 'dart:typed_data';

/// Binding verso l'oggetto `window.AccordionPitch` definito in `web/bridge.js`.
@JS('AccordionPitch')
external _AccordionPitchApi get _accordionPitch;

extension type _AccordionPitchApi._(JSObject _) implements JSObject {
  external JSPromise<ExtractResult> extractFromBytes(
    JSUint8Array data,
    JSObject options,
    JSFunction onProgress,
  );

  external JSPromise<JSAny?> renderScore(String elementId, String musicXml);
}

/// Risultato dell'estrazione restituito dal bridge JS.
extension type ExtractResult._(JSObject _) implements JSObject {
  external String get musicXml;
  external String get midiBase64;

  /// Array JSON delle "voci" (entries) nel formato Taccuino Fisarmonica.
  external String get taccuinoEntriesJson;
  external int get noteCount;
  external double get durationSeconds;
}

/// Estrae le note dall'audio grezzo e produce MusicXML + MIDI.
///
/// [onProgress] riceve un valore 0..1 mentre il modello elabora l'audio.
Future<ExtractResult> extractNotes(
  Uint8List bytes, {
  required int tempo,
  double onsetThreshold = 0.5,
  double frameThreshold = 0.3,
  int minNoteLength = 11,
  void Function(double progress)? onProgress,
}) {
  final options = <String, Object?>{
    'tempo': tempo,
    'onsetThreshold': onsetThreshold,
    'frameThreshold': frameThreshold,
    'minNoteLength': minNoteLength,
  }.jsify() as JSObject;

  final cb = ((JSAny? p) {
    if (onProgress == null) return;
    final value = p.dartify();
    if (value is num) onProgress(value.toDouble().clamp(0.0, 1.0));
  }).toJS;

  return _accordionPitch.extractFromBytes(bytes.toJS, options, cb).toDart;
}

/// Disegna lo spartito MusicXML nell'elemento HTML [elementId].
Future<void> renderScore(String elementId, String musicXml) async {
  await _accordionPitch.renderScore(elementId, musicXml).toDart;
}
