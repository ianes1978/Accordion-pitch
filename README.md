# Accordion Pitch 🎹

App **Flutter Web** che, a partire da un file audio, estrae le note e le trascrive in uno **spartito**. Tutta l'elaborazione avviene **nel browser** — nessun server — quindi può essere pubblicata gratuitamente su **GitHub Pages**.

## Come funziona

```
File audio ──▶ Web Audio API (decodifica + ricampionamento a 22.05 kHz)
           ──▶ @spotify/basic-pitch  (TensorFlow.js)  →  eventi nota (MIDI, tempo, durata)
           ──▶ quantizzazione ritmica → MusicXML   +   export MIDI (@tonejs/midi)
           ──▶ OpenSheetMusicDisplay  →  spartito a schermo
```

- **Estrazione note**: [`@spotify/basic-pitch`](https://github.com/spotify/basic-pitch-ts), il modello di trascrizione di Spotify, eseguito lato client con TensorFlow.js.
- **Spartito**: [OpenSheetMusicDisplay](https://opensheetmusicdisplay.org/) renderizza il MusicXML generato.
- **Export**: MusicXML (apribile in MuseScore/Finale), MIDI (che mantiene tutta
  la polifonia rilevata) e **Taccuino Fisarmonica** (`.json`).

### Export Taccuino Fisarmonica (.json)

Esporta la melodia come lista di *voci* (`entries`) nel formato dell'app
Taccuino Fisarmonica, pronto da importare (Lista → Importa file). Il file è un
oggetto `{ "name", "savedAt", "entries" }` (forma "nuda" con `entries`,
accettata dall'import). Ogni nota diventa una voce `{ "m": [midi], "l": durata }`
con le note **ripiegate nel range tastiera 59–84** e `l` (trattini) dedotta
dalla quantizzazione. Non vengono rilevati diteggiatura, bassi, abbellimenti o
testi di sezione.

> Lo spartito a schermo mostra la **linea melodica predominante** (riduzione monofonica) per restare leggibile. Il MIDI esportato conserva invece **tutte** le note rilevate.

## Struttura del progetto

```
lib/
  main.dart                # UI Flutter (upload, tempo, download)
  basic_pitch_interop.dart # binding JS interop verso window.AccordionPitch
  score_view.dart          # contenitore HTML per OpenSheetMusicDisplay
js_bridge/
  src/bridge.js            # basic-pitch + MusicXML + OSMD (bundle con esbuild)
  package.json
web/
  index.html               # carica bridge.js
  bridge.js                # GENERATO in CI da js_bridge (git-ignored)
.github/workflows/deploy.yml  # build + deploy su GitHub Pages
```

## Sviluppo in locale

Servono [Flutter](https://docs.flutter.dev/get-started/install) e Node 18+.

```bash
# 1. costruisci il bridge JS in web/bridge.js
cd js_bridge && npm install && npm run build && cd ..

# 2. dipendenze Flutter
flutter pub get

# 3. avvia in locale
flutter run -d chrome
```

## Deploy su GitHub Pages

Il workflow `.github/workflows/deploy.yml` fa build e deploy a ogni push su
`main` o sul branch di sviluppo. **Una configurazione manuale una tantum**:

1. Vai su **Settings → Pages** del repository.
2. In **Build and deployment → Source** scegli **GitHub Actions**.

Dopo il primo deploy l'app sarà su:
**https://ianes1978.github.io/Accordion-pitch/**

> Il `--base-href /Accordion-pitch/` nel workflow deve corrispondere **esatta-
> mente** (maiuscole incluse) al nome del repository: gli URL di GitHub Pages
> sono case-sensitive. Se rinomini il repo, aggiorna quel valore.

## Note

- Al **primo avvio** il browser scarica il modello di basic-pitch (~qualche MB) dalla CDN jsDelivr; le volte successive è in cache. L'URL è sovrascrivibile impostando `window.ACCORDION_PITCH_MODEL_URL` prima di `bridge.js`.
- Imposta il **Tempo (BPM)** corretto prima di analizzare: influenza la quantizzazione ritmica e quindi la leggibilità dello spartito.
- Le **impostazioni avanzate** (soglie di onset/frame, durata minima nota) permettono di ripulire trascrizioni rumorose.

## App Android (APK)

Oltre alla versione web, il repo produce un **APK Android**. Poiché il motore di
estrazione è tutto web (basic-pitch gira in TensorFlow.js nel browser), l'app
Android è un **guscio WebView** (`lib/main_mobile.dart`, basato su
`flutter_inappwebview`) che apre l'app pubblicata su GitHub Pages: riusa il 100%
del lavoro e l'estrazione funziona sul telefono.

- Il workflow `.github/workflows/release-apk.yml` builda l'APK a ogni push
  (scaricabile come **artifact** del run) e lo **allega a una GitHub Release**
  quando pushi un tag `v*`:

  ```bash
  git tag v1.0.0 && git push origin v1.0.0
  ```

- La cartella `android/` non è nel repo: la genera la CI con `flutter create`.
  L'APK è firmato con la debug key (installabile via sideload; per la
  pubblicazione su Play Store servirebbe una keystore dedicata).

> **Serve connessione**: il guscio carica il sito pubblicato e scarica il
> modello alla prima apertura. Il **download** di MusicXML/MIDI dall'interno
> della WebView può essere limitato su Android (limitazione nota delle WebView
> con i blob URL); l'estrazione e la visualizzazione dello spartito funzionano.

## Roadmap

- [ ] Modalità **dal vivo** (microfono) con estrazione in tempo reale.
- [ ] Spartito polifonico (accordi / voci multiple).
- [ ] Rilevamento automatico di tempo e tonalità.
