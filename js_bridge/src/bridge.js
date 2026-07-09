// Accordion Pitch — JS bridge
//
// Espone su `window.AccordionPitch` le funzioni chiamate dall'app Flutter Web:
//   - extractFromBytes(uint8, options, onProgress): decodifica l'audio, esegue
//     basic-pitch (TensorFlow.js) e restituisce { musicXml, midiBase64,
//     noteCount, durationSeconds }.
//   - renderScore(elementId, musicXml): disegna lo spartito con
//     OpenSheetMusicDisplay dentro l'elemento indicato.
//
// Tutto gira nel browser: nessun backend, adatto a GitHub Pages.

import * as BasicPitchNS from '@spotify/basic-pitch';
import * as MidiNS from '@tonejs/midi';
import * as OsmdNS from 'opensheetmusicdisplay';

// I pacchetti espongono i simboli in forme diverse a seconda dell'interop
// CJS/ESM: risolviamo con fallback per essere indipendenti dal bundler.
function pick(ns, name) {
  return ns[name] ?? ns.default?.[name] ?? ns[name.toLowerCase()]?.[name];
}

const BasicPitch = pick(BasicPitchNS, 'BasicPitch');
const noteFramesToTime = pick(BasicPitchNS, 'noteFramesToTime');
const addPitchBendsToNoteEvents = pick(BasicPitchNS, 'addPitchBendsToNoteEvents');
const outputToNotesPoly = pick(BasicPitchNS, 'outputToNotesPoly');
const Midi = pick(MidiNS, 'Midi');
const OpenSheetMusicDisplay = pick(OsmdNS, 'OpenSheetMusicDisplay');

// Il modello di basic-pitch (model.json + shard di pesi) viene servito dalla CDN
// jsDelivr, che espone header CORS permissivi. Sovrascrivibile via
// window.ACCORDION_PITCH_MODEL_URL prima del caricamento dello script.
const DEFAULT_MODEL_URL =
  'https://cdn.jsdelivr.net/npm/@spotify/basic-pitch@1.0.1/model/model.json';

// basic-pitch lavora a 22050 Hz.
const TARGET_SAMPLE_RATE = 22050;

let cachedModelPromise = null;

function modelUrl() {
  return (
    (typeof window !== 'undefined' && window.ACCORDION_PITCH_MODEL_URL) ||
    DEFAULT_MODEL_URL
  );
}

// --- Decodifica + ricampionamento -----------------------------------------

async function decodeToMono22k(arrayBuffer) {
  const AudioCtx = window.AudioContext || window.webkitAudioContext;
  const decodeCtx = new AudioCtx();
  let decoded;
  try {
    decoded = await decodeCtx.decodeAudioData(arrayBuffer.slice(0));
  } finally {
    // Alcuni browser non chiudono da soli il context di decodifica.
    if (decodeCtx.state !== 'closed') {
      decodeCtx.close().catch(() => {});
    }
  }

  const durationSeconds = decoded.duration;
  const frameCount = Math.ceil(durationSeconds * TARGET_SAMPLE_RATE);
  const offline = new OfflineAudioContext(1, frameCount, TARGET_SAMPLE_RATE);
  const source = offline.createBufferSource();
  source.buffer = decoded;
  source.connect(offline.destination);
  source.start(0);
  const rendered = await offline.startRendering();
  return { buffer: rendered, durationSeconds };
}

// --- Estrazione note --------------------------------------------------------

async function runBasicPitch(audioBuffer, options, onProgress) {
  if (!cachedModelPromise) {
    cachedModelPromise = Promise.resolve(new BasicPitch(modelUrl()));
  }
  const basicPitch = await cachedModelPromise;

  const frames = [];
  const onsets = [];
  const contours = [];

  await basicPitch.evaluateModel(
    audioBuffer,
    (f, o, c) => {
      frames.push(...f);
      onsets.push(...o);
      contours.push(...c);
    },
    (p) => {
      if (typeof onProgress === 'function') {
        try {
          onProgress(p);
        } catch (_) {
          /* ignore */
        }
      }
    },
  );

  const onsetThreshold = options.onsetThreshold ?? 0.5;
  const frameThreshold = options.frameThreshold ?? 0.3;
  const minNoteLength = options.minNoteLength ?? 11;

  const notes = noteFramesToTime(
    addPitchBendsToNoteEvents(
      contours,
      outputToNotesPoly(
        frames,
        onsets,
        onsetThreshold,
        frameThreshold,
        minNoteLength,
      ),
    ),
  );
  return notes;
}

// --- MIDI (mantiene tutta la polifonia) ------------------------------------

function notesToMidiBase64(notes, tempo) {
  const midi = new Midi();
  midi.header.setTempo(tempo);
  const track = midi.addTrack();
  for (const n of notes) {
    track.addNote({
      midi: Math.round(n.pitchMidi),
      time: n.startTimeSeconds,
      duration: Math.max(0.05, n.durationSeconds),
      velocity: Math.max(0.1, Math.min(1, n.amplitude || 0.7)),
    });
  }
  const bytes = midi.toArray();
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary);
}

// --- Riduzione monofonica per lo spartito ----------------------------------
// Per uno spartito leggibile in v1 estraiamo la linea melodica predominante:
// in caso di sovrapposizione temporale teniamo la nota con ampiezza maggiore.

function monophonicLine(notes) {
  const sorted = [...notes].sort(
    (a, b) =>
      a.startTimeSeconds - b.startTimeSeconds ||
      (b.amplitude || 0) - (a.amplitude || 0),
  );
  const out = [];
  let lastEnd = 0;
  for (const n of sorted) {
    const start = n.startTimeSeconds;
    const end = start + Math.max(0.05, n.durationSeconds);
    // Sovrapposizione con la nota già scelta: scartiamo (teniamo la precedente,
    // che è più forte o più vicina all'inizio).
    if (start < lastEnd - 0.03) continue;
    out.push({ start, end, midi: Math.round(n.pitchMidi) });
    lastEnd = end;
  }
  return out;
}

// --- Quantizzazione su griglia di sedicesimi (4/4) --------------------------

function quantize(mono, tempo) {
  const secPerQuarter = 60 / tempo;
  const grid = secPerQuarter / 4; // durata di un sedicesimo
  const raw = mono.map((n) => ({
    startSix: Math.round(n.start / grid),
    durSix: Math.max(1, Math.round((n.end - n.start) / grid)),
    midi: n.midi,
  }));
  raw.sort((a, b) => a.startSix - b.startSix);
  // Rimuove sovrapposizioni residue dopo l'arrotondamento.
  const cleaned = [];
  let cursor = 0;
  for (const e of raw) {
    const s = Math.max(e.startSix, cursor);
    let d = e.durSix - (s - e.startSix);
    if (d < 1) d = 1;
    cleaned.push({ startSix: s, durSix: d, midi: e.midi });
    cursor = s + d;
  }
  return cleaned;
}

// Scompone una durata (in sedicesimi) in valori musicali rappresentabili.
function decompose(sixteenths) {
  const units = [16, 12, 8, 6, 4, 3, 2, 1];
  const out = [];
  let r = sixteenths;
  for (const u of units) {
    while (r >= u) {
      out.push(u);
      r -= u;
    }
  }
  return out.length ? out : [1];
}

function sixToType(d) {
  switch (d) {
    case 16: return { type: 'whole', dots: 0 };
    case 12: return { type: 'half', dots: 1 };
    case 8: return { type: 'half', dots: 0 };
    case 6: return { type: 'quarter', dots: 1 };
    case 4: return { type: 'quarter', dots: 0 };
    case 3: return { type: 'eighth', dots: 1 };
    case 2: return { type: 'eighth', dots: 0 };
    case 1: return { type: '16th', dots: 0 };
    default: return { type: '16th', dots: 0 };
  }
}

function midiToPitch(m) {
  const names = [
    ['C', 0], ['C', 1], ['D', 0], ['D', 1], ['E', 0], ['F', 0],
    ['F', 1], ['G', 0], ['G', 1], ['A', 0], ['A', 1], ['B', 0],
  ];
  const pc = ((m % 12) + 12) % 12;
  const [step, alter] = names[pc];
  const octave = Math.floor(m / 12) - 1;
  return { step, alter, octave };
}

// Suddivide note e pause in misure di 4/4, spezzando alle stanghette con legature.
function buildMeasures(events) {
  const perMeasure = 16;
  const totalSix = events.length
    ? Math.max(...events.map((e) => e.startSix + e.durSix))
    : perMeasure;
  const totalMeasures = Math.max(1, Math.ceil(totalSix / perMeasure));
  const buckets = Array.from({ length: totalMeasures }, () => []);

  // Sequenza continua di segmenti nota/pausa (riempie i vuoti con pause).
  const segs = [];
  let cursor = 0;
  for (const e of events) {
    if (e.startSix > cursor) {
      segs.push({ rest: true, start: cursor, dur: e.startSix - cursor, midi: null });
    }
    segs.push({ rest: false, start: e.startSix, dur: e.durSix, midi: e.midi });
    cursor = e.startSix + e.durSix;
  }
  const end = totalMeasures * perMeasure;
  if (cursor < end) {
    segs.push({ rest: true, start: cursor, dur: end - cursor, midi: null });
  }

  for (const seg of segs) {
    let s = seg.start;
    let rem = seg.dur;
    const pieces = [];
    while (rem > 0) {
      const m = Math.floor(s / perMeasure);
      const mEnd = (m + 1) * perMeasure;
      const chunk = Math.min(rem, mEnd - s);
      for (const d of decompose(chunk)) pieces.push({ m, d });
      s += chunk;
      rem -= chunk;
    }
    pieces.forEach((p, i) => {
      buckets[p.m].push({
        rest: seg.rest,
        midi: seg.midi,
        durSix: p.d,
        tieStop: !seg.rest && i > 0,
        tieStart: !seg.rest && i < pieces.length - 1,
      });
    });
  }
  return buckets;
}

function noteToXml(item) {
  const { type, dots } = sixToType(item.durSix);
  const dur = item.durSix; // divisions=4 → 1 sedicesimo = 1
  const dotEls = '<dot/>'.repeat(dots);
  if (item.rest) {
    return `<note><rest/><duration>${dur}</duration><type>${type}</type>${dotEls}</note>`;
  }
  const { step, alter, octave } = midiToPitch(item.midi);
  const tieEls =
    (item.tieStop ? '<tie type="stop"/>' : '') +
    (item.tieStart ? '<tie type="start"/>' : '');
  const tiedEls =
    (item.tieStop ? '<tied type="stop"/>' : '') +
    (item.tieStart ? '<tied type="start"/>' : '');
  const alterEl = alter ? `<alter>${alter}</alter>` : '';
  const notations = tiedEls ? `<notations>${tiedEls}</notations>` : '';
  return (
    `<note>${tieEls}<pitch><step>${step}</step>${alterEl}` +
    `<octave>${octave}</octave></pitch><duration>${dur}</duration>` +
    `<type>${type}</type>${dotEls}${notations}</note>`
  );
}

function notesToMusicXml(notes, tempo) {
  const mono = monophonicLine(notes);
  const quantized = quantize(mono, tempo);
  const measures = buildMeasures(quantized);

  // Chiave in base al registro medio.
  const avg =
    quantized.length > 0
      ? quantized.reduce((s, e) => s + e.midi, 0) / quantized.length
      : 71;
  const clef =
    avg >= 57
      ? '<clef><sign>G</sign><line>2</line></clef>'
      : '<clef><sign>F</sign><line>4</line></clef>';

  const measureXml = measures
    .map((items, i) => {
      const attrs =
        i === 0
          ? `<attributes><divisions>4</divisions>` +
            `<key><fifths>0</fifths></key>` +
            `<time><beats>4</beats><beat-type>4</beat-type></time>` +
            `${clef}</attributes>` +
            `<direction placement="above"><direction-type><metronome>` +
            `<beat-unit>quarter</beat-unit><per-minute>${tempo}</per-minute>` +
            `</metronome></direction-type><sound tempo="${tempo}"/></direction>`
          : '';
      const noteXml = (items.length ? items : [{ rest: true, durSix: 16 }])
        .map(noteToXml)
        .join('');
      return `<measure number="${i + 1}">${attrs}${noteXml}</measure>`;
    })
    .join('');

  return (
    `<?xml version="1.0" encoding="UTF-8"?>` +
    `<!DOCTYPE score-partwise PUBLIC "-//Recordare//DTD MusicXML 3.1 Partwise//EN" ` +
    `"http://www.musicxml.org/dtds/partwise.dtd">` +
    `<score-partwise version="3.1">` +
    `<work><work-title>Accordion Pitch — Trascrizione</work-title></work>` +
    `<part-list><score-part id="P1"><part-name>Melodia</part-name></score-part></part-list>` +
    `<part id="P1">${measureXml}</part>` +
    `</score-partwise>`
  );
}

// --- Export "Taccuino Fisarmonica" (.json) ----------------------------------
// Formato dell'app per annotare assoli di fisarmonica: una lista di "voci"
// (entries). Esportiamo la melodia monofonica come sequenza di note, ripiegate
// nel range della tastiera (59..84) e con durata `l` (trattini) dedotta dalla
// quantizzazione. Diteggiatura, bassi, abbellimenti e testi non sono rilevati.

function foldToKeyboard(midi) {
  let m = midi;
  while (m < 59) m += 12;
  while (m > 84) m -= 12;
  return m;
}

function notesToTaccuinoEntries(notes, tempo) {
  const mono = monophonicLine(notes);
  const quantized = quantize(mono, tempo);
  return quantized.map((e) => {
    const entry = { m: [foldToKeyboard(e.midi)] };
    const l = Math.min(8, Math.max(0, e.durSix - 1));
    if (l > 0) entry.l = l;
    return entry;
  });
}

// --- API pubblica -----------------------------------------------------------

async function extractFromBytes(uint8, options, onProgress) {
  const opts = options || {};
  const tempo = Math.max(30, Math.min(300, Math.round(opts.tempo || 120)));
  const arrayBuffer = uint8.buffer.slice(
    uint8.byteOffset,
    uint8.byteOffset + uint8.byteLength,
  );

  const { buffer, durationSeconds } = await decodeToMono22k(arrayBuffer);
  const notes = await runBasicPitch(buffer, opts, onProgress);

  const musicXml = notesToMusicXml(notes, tempo);
  const midiBase64 = notesToMidiBase64(notes, tempo);
  const taccuinoEntriesJson = JSON.stringify(
    notesToTaccuinoEntries(notes, tempo),
  );

  return {
    musicXml,
    midiBase64,
    taccuinoEntriesJson,
    noteCount: notes.length,
    durationSeconds,
  };
}

let osmd = null;

async function renderScore(elementId, musicXml) {
  // L'HtmlElementView di Flutter potrebbe montare il div poco dopo: attendiamo.
  let el = document.getElementById(elementId);
  for (let i = 0; i < 40 && !el; i++) {
    await new Promise((r) => setTimeout(r, 50));
    el = document.getElementById(elementId);
  }
  if (!el) throw new Error(`Elemento #${elementId} non trovato`);

  if (!osmd || osmd.container !== el) {
    osmd = new OpenSheetMusicDisplay(el, {
      autoResize: true,
      backend: 'svg',
      drawTitle: true,
      drawPartNames: false,
    });
  }
  await osmd.load(musicXml);
  osmd.render();
}

window.AccordionPitch = { extractFromBytes, renderScore };
