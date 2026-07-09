// Entrypoint Android (APK): guscio nativo che apre l'app web dentro una WebView.
//
// Il motore di estrazione (basic-pitch / TensorFlow.js) gira nella WebView,
// quindi riusiamo il 100% dell'app web pubblicata su GitHub Pages senza
// reimplementare nulla in nativo. Questo file NON importa il codice web-only
// (dart:js_interop / dart:ui_web), così `flutter build apk` compila solo il
// guscio WebView.
//
// Build:  flutter build apk --release --target lib/main_mobile.dart

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// URL dell'app pubblicata su GitHub Pages.
const String appUrl = 'https://ianes1978.github.io/accordion-pitch/';

void main() => runApp(const AccordionPitchMobile());

class AccordionPitchMobile extends StatelessWidget {
  const AccordionPitchMobile({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Accordion Pitch',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF6750A4),
      ),
      home: const WebShell(),
    );
  }
}

class WebShell extends StatefulWidget {
  const WebShell({super.key});

  @override
  State<WebShell> createState() => _WebShellState();
}

class _WebShellState extends State<WebShell> {
  InAppWebViewController? _controller;
  double _progress = 0;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final controller = _controller;
        if (controller != null && await controller.canGoBack()) {
          await controller.goBack();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              if (_progress < 1)
                LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                ),
              Expanded(
                child: InAppWebView(
                  initialUrlRequest: URLRequest(url: WebUri(appUrl)),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true,
                    mediaPlaybackRequiresUserGesture: false,
                    allowFileAccess: true,
                    allowContentAccess: true,
                    useHybridComposition: true,
                    supportZoom: false,
                  ),
                  onWebViewCreated: (c) => _controller = c,
                  onProgressChanged: (c, progress) {
                    setState(() => _progress = progress / 100);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
