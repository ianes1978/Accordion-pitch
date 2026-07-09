import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Tipo di view e id dell'elemento DOM in cui OpenSheetMusicDisplay disegna.
const String scoreViewType = 'accordion-osmd-score';
const String scoreElementId = 'accordion-osmd-host';

bool _registered = false;

/// Registra la view factory che crea il contenitore HTML per lo spartito.
/// Va chiamata una volta all'avvio (prima di usare [ScoreView]).
void registerScoreView() {
  if (_registered) return;
  _registered = true;
  ui_web.platformViewRegistry.registerViewFactory(scoreViewType, (int viewId) {
    final div = web.document.createElement('div') as web.HTMLDivElement;
    div.id = scoreElementId;
    div.style.width = '100%';
    div.style.minHeight = '320px';
    div.style.background = '#ffffff';
    div.style.borderRadius = '12px';
    div.style.padding = '12px';
    div.style.boxSizing = 'border-box';
    div.style.overflow = 'auto';
    return div;
  });
}

/// Widget che incapsula il contenitore DOM di OpenSheetMusicDisplay.
class ScoreView extends StatelessWidget {
  const ScoreView({super.key});

  @override
  Widget build(BuildContext context) {
    return const HtmlElementView(viewType: scoreViewType);
  }
}
