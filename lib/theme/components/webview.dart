import 'dart:async';
import 'dart:developer' as dev;

import 'package:audio_diaries_flutter/core/usecases/webview_survey_detector.dart';
import 'package:audio_diaries_flutter/services/pendo_service.dart';
import 'package:audio_diaries_flutter/theme/components/cards.dart';
import 'package:audio_diaries_flutter/theme/custom_colors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:audio_diaries_flutter/l10n/app_localizations.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/utils/errorCodes.dart';

class CustomWebViewWidget extends StatefulWidget {
  final String url;
  final Function(bool?) onComplete;
  final Function(dynamic) errorText;
  const CustomWebViewWidget(
      {super.key,
      required this.url,
      required this.onComplete,
      required this.errorText});

  @override
  State<CustomWebViewWidget> createState() => CustomWebViewWidgetState();
}

class CustomWebViewWidgetState extends State<CustomWebViewWidget> {
  WebViewController? controller;

  Timer? _checkTimer;
  Timer? _startTimer;
  bool surveyCompleted = false;
  int _embedKey = 0;

  //ui elements
  bool loading = false;
  WebViewError? webViewError;
  bool timeOut = true;
  bool _invalidUrl = false;

  late final uri = Uri.tryParse(widget.url);
  String currentUrl = "";

  @override
  void initState() {
    super.initState();
    currentUrl = widget.url;
    if (uri != null && uri!.hasScheme) {
      controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(NavigationDelegate(
          onPageStarted: (url) {
            currentUrl = url;
            _checkTimer?.cancel();
            if (mounted && webViewError == null) {
              setState(() {
                loading = true;
                timeOut = true;
              });
              _startTimeout();
            }
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            if (webViewError != null) return;

            if (mounted) {
              setState(() {
                loading = false;
                timeOut = false;
              });
              _startPeriodicCheck();
            }
          },
          onWebResourceError: (error) {
            dev.log(
                'onWebResourceError triggered: ${error.errorCode} | ${error.description} | ${error.errorType} | ${error.isForMainFrame}');
            track({
              "code": error.errorCode,
              "description": error.description,
              "type": error.errorType.toString(),
              "main_frame": error.isForMainFrame,
            });
            if (error.isForMainFrame != true) return;

            if (error.description.toLowerCase().contains('cancelled')) return;

            if (error.description.contains("net::ERR_INTERNET_DISCONNECTED")) {
              if (mounted) {
                setState(() {
                  webViewError =
                      WebResourceErrorGroups.getNoInternetWebViewError(
                          AppLocalizations.of(context),
                          initial: true);
                  loading = false;
                });
                _checkTimer?.cancel();
                _startTimer?.cancel();
              }
              return;
            }
            if (mounted) {
              setState(() {
                webViewError = WebResourceErrorGroups.getWebViewError(
                    AppLocalizations.of(context),
                    error.errorType ?? WebResourceErrorType.unknown);
                loading = false;
              });
              _checkTimer?.cancel();
              _startTimer?.cancel();
            }
          },
          onHttpError: (error) {
            final errorUri = error.request?.uri;
            final currentUri = Uri.tryParse(currentUrl);

            if (errorUri == null || currentUri == null) return;

            // Ensure the error is for the main page, not a sub-resource
            final isMainPage = errorUri.host == currentUri.host &&
                errorUri.path == currentUri.path &&
                errorUri.query == currentUri.query;

            if (!isMainPage) return;

            dev.log('onHttpError triggered: ${error.response?.statusCode}');

            if (webViewError != null) {
              _checkTimer?.cancel();
              _startTimer?.cancel();
              return;
            }

            track({
              "code": error.response?.statusCode ?? 'unknown',
              "type": 'HTTP Error',
            });
            if (mounted) {
              setState(() {
                webViewError = HttpErrorGroups.getWebViewError(
                    AppLocalizations.of(context),
                    error.response?.statusCode ?? 404);
                loading = false;
              });

              _checkTimer?.cancel();
              _startTimer?.cancel();
            }
          },
        ))
        ..loadRequest(Uri.parse(widget.url));
    } else {
      // Handle invalid URL at start
      // The localized error is built in didChangeDependencies, because
      // AppLocalizations is not available from initState.
      loading = false;
      _invalidUrl = true;

      // Cancel any survey checking
      _checkTimer?.cancel();
      _startTimer?.cancel();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_invalidUrl && webViewError == null) {
      webViewError =
          HttpErrorGroups.getWebViewError(AppLocalizations.of(context), 404);
    }
  }

  @override
  void dispose() {
    _checkTimer?.cancel();
    _startTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Center(
          child: CircularProgressIndicator(
        color: CustomColors.productNormalActive,
        strokeCap: StrokeCap.round,
        strokeWidth: 8,
      ));
    }

    if (webViewError != null) {
      return Container(
        color: Colors.white,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 19.0),
            child: WebViewErrorCard(
                title: webViewError!.title,
                message: webViewError!.message,
                buttonText: webViewError!.buttonText,
                icon: webViewError!.icon,
                showContactResearch: webViewError!.contactResearcher,
                onRetry: _reTry,
                skip: _skip,
                connection: webViewError!.connected,
                screenChange: _screenChange),
          ),
        ),
      );
    }
    if (controller == null) return const SizedBox.shrink();
    return WebViewWidget(key: ValueKey(_embedKey), controller: controller!);
  }

  void _reTry() async {
    // Cancel the timers first
    _startTimer?.cancel();
    _startTimer = null;

    // Reset ALL state variables
    setState(() {
      loading = true;
      timeOut = true;
      webViewError = null;
      surveyCompleted = false;
    });

    // Notify parent
    widget.onComplete(false);

    // Small delay to let the UI rebuild for iOS
    await Future.delayed(const Duration(milliseconds: 80));

    // force a fresh navigation on iOS
    final cacheBustedUrl = Uri.parse(
      '${widget.url}${widget.url.contains('?') ? '&' : '?'}_ts=${DateTime.now().millisecondsSinceEpoch}',
    );

    try {
      await controller?.loadRequest(cacheBustedUrl);
      // Give a moment for the page to start loading
      await Future.delayed(const Duration(milliseconds: 120));
      return;
    } catch (e) {
      dev.log('loadRequest(cacheBustedUrl) failed: $e');
    }
  }

  void _startTimeout() async {
    _startTimer?.cancel();
    _startTimer = Timer(Duration(seconds: 15), () {
      if (mounted && timeOut) {
        dev.log("connection Time Out");
        final error = WebResourceErrorGroups.getWebViewError(
            AppLocalizations.of(context), WebResourceErrorType.timeout);
        setState(() {
          loading = false;
          timeOut = false;
          webViewError = error;
        });

        track({
          "code": "timeout",
          "type": error.errorType.toString(),
        });
        _checkTimer?.cancel();
        _startTimer?.cancel();
      }
    });
  }

  void _skip() {
    _startTimer?.cancel();
    widget.errorText(webViewError?.title ?? '');
    widget.onComplete(null);
  }

  void _screenChange() {
    setState(() {
      webViewError = WebResourceErrorGroups.getNoInternetWebViewError(
          AppLocalizations.of(context));
    });
  }

  // One-shot end-string check called at the moment the user taps Finish or Close.
  // Uses plain text matching (getEndStringDetector) rather than the DOM selector
  // polling logic (detectSurveyPlatform) — a simpler, independent failsafe.
  // Returns null for unknown platforms so analytics can distinguish
  // "no detector" from a confirmed false-negative.
  Future<bool?> checkEndString() async {
    if (controller == null) return null;
    final js = getEndStringDetector(widget.url);
    if (js == null) return null;
    try {
      final result = await controller!.runJavaScriptReturningResult(js);
      return result == true;
    } catch (e) {
      return null;
    }
  }

  void resetSurvey() {
    if (!mounted) return;
    _checkTimer?.cancel();
    setState(() {
      surveyCompleted = false;
      _embedKey++;
    });
    if (!loading && webViewError == null) {
      _startPeriodicCheck();
    }
  }

  void _startPeriodicCheck() {
    _checkTimer?.cancel();

    // Check every 250 milliseconds
    _checkTimer = Timer.periodic(Duration(milliseconds: 250), (timer) {
      detectSurveyFinish();
    });
  }

  void detectSurveyFinish() async {
    // Don't run survey checks if there's an error
    if (controller == null || webViewError != null || loading) {
      _checkTimer?.cancel();
      return;
    }

    final String javaScript = detectSurveyPlatform(widget.url);

    final data =
        await controller!.runJavaScriptReturningResult(javaScript).catchError(
      (error) {
        // Handle any errors that occur during JavaScript execution
        dev.log('Error running JavaScript: $error');
        track({
          "code": "js_execution_error",
          "description": error.toString(),
        });
        return false;
      },
    );
    if (data == true && mounted) {
      // Add a small delay to double-check, preventing false positives during transitions
      await Future.delayed(Duration(milliseconds: 500));

      // Run the check one more time to confirm
      final confirmData =
          await controller?.runJavaScriptReturningResult(javaScript);

      if (confirmData == true &&
          !loading &&
          mounted &&
          webViewError == null &&
          !surveyCompleted) {
        setState(() {
          surveyCompleted = true;
        });
        _checkTimer?.cancel();
        widget.onComplete(true);
      } else if (mounted) {
        // If the confirmation check fails, reset the surveyCompleted state
        setState(() {
          surveyCompleted = false;
        });
      }
    } else if (mounted) {
      // If the initial check fails, reset the surveyCompleted state
      setState(() {
        surveyCompleted = false;
      });
    }
  }

  Future<void> track(Map<String, dynamic> data) async {
    if (kReleaseMode) {
      await PendoService.track("Webview Error", data);
    }
  }
}
