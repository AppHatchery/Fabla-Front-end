import 'dart:async';
import 'dart:io';
import 'dart:developer' as dev;
import 'dart:math';

import 'package:audio_diaries_flutter/core/usecases/video_image_thumbnail.dart';
import 'package:audio_diaries_flutter/core/utils/statuses.dart';
import 'package:audio_diaries_flutter/main.dart';
import 'package:audio_diaries_flutter/screens/diary/data/prompt.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/recording.dart';
import 'package:audio_diaries_flutter/screens/diary/presentation/widgets/question_widgets.dart';
import 'package:audio_diaries_flutter/services/audio_recording_service.dart';
import 'package:audio_diaries_flutter/services/recording_live_activity_service.dart';
import 'package:audio_diaries_flutter/services/recording_live_update_service.dart';
import 'package:audio_diaries_flutter/services/pendo_service.dart'
    show PendoService;
import 'package:audio_diaries_flutter/theme/components/waveform.dart';
import 'package:audio_diaries_flutter/theme/components/webview.dart';
import 'package:audio_diaries_flutter/theme/custom_colors.dart';
import 'package:audio_diaries_flutter/theme/overlays/keyboard_overlay.dart';
import 'package:camera/camera.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gradient_borders/box_borders/gradient_box_border.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:rive/rive.dart' as r;
import 'package:video_player/video_player.dart';

import '../../core/usecases/font_scaler_detector_and_adjuster.dart';
import '../../core/usecases/webview_survey_detector.dart';
import '../../core/utils/formatter.dart';
import '../../services/crashlytics_service.dart';
import '../components/buttons.dart';
import '../custom_icons.dart';
import '../custom_typography.dart';
import 'pop_ups.dart';

/// Bottom Modal for when the user needs to record.
class BottomRecordingModal extends StatefulWidget {
  final int promptId;
  final String question;
  final String? hint;
  final Duration? suggested;
  final Duration? limit;
  final ValueChanged<String?>? onSave;
  final String? subtitle;

  /// 1-based position of this question and the diary's question count, shown
  /// as "Q3 of 8" on the Android Live Update notification and the iOS Live
  /// Activity.
  final int? questionNumber;
  final int? questionCount;

  const BottomRecordingModal(
      {super.key,
      required this.promptId,
      required this.onSave,
      required this.question,
      this.suggested,
      this.limit,
      this.hint,
      this.questionNumber,
      this.questionCount,
      required this.subtitle});

  @override
  State<BottomRecordingModal> createState() => _BottomRecordingModalState();
}

class _BottomRecordingModalState extends State<BottomRecordingModal>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  /// Everything about capturing the answer — the recorder, the audio session,
  /// the foreground service, the wakelock, the elapsed timer, the file. This
  /// modal only renders what the service publishes and forwards taps to it.
  late final AudioRecordingService _recordingService;

  /// Mirrors the take onto the iOS Lock Screen and Dynamic Island.
  late final RecordingLiveActivityService _liveActivity;

  /// Mirrors the take onto the Android Live Update notification.
  late final RecordingLiveUpdateService _liveUpdate;

  /// Last phase pushed to [_liveUpdate], null when hidden. The native side
  /// ticks elapsed time itself, so only phase changes need sending.
  RecordingLiveUpdatePhase? _liveUpdatePhase;

  /// Clears the waveform. Purely a display concern — the service has no
  /// opinion on it — so it stays here.
  final ValueNotifier<bool> _erase = ValueNotifier<bool>(false);

  /// Held while [save] or [redo] is running.
  ///
  /// Both hang off controls that sit side by side in the completed state, and
  /// both await before they act, so a double tap — or one of each — would
  /// otherwise run twice over the same take: two answer rows for one file, and
  /// a second [Navigator.pop] taking the route underneath this one with it.
  ///
  /// Released once the attempt finishes rather than on first use, so a save
  /// whose `onSave` threw can still be retried.
  bool _completingTake = false;

  ScrollController scrollController = ScrollController();

  //Animation
  r.File? _riveFile;
  r.RiveWidgetController? _riveController;
  double animationHeight = 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Deliberately fire-and-forget: both handlers report their own failures
    // and never throw, so nothing can escape into
    // PlatformDispatcher.onError and be logged as a fatal.
    if (state == AppLifecycleState.paused) {
      unawaited(_recordingService.handleAppBackgrounded());
    }

    if (state == AppLifecycleState.resumed) {
      unawaited(_recordingService.handleAppResumed());
    }

    super.didChangeAppLifecycleState(state);
  }

  @override
  void initState() {
    _recordingService = AudioRecordingService(
      promptId: widget.promptId,
      limit: widget.limit,
      onLimitReached: () => unawaited(save()),
    );
    unawaited(_recordingService.initialize());
    _liveActivity = RecordingLiveActivityService(
      // The same length the sheet's own timer and progress bar show.
      limit: _displayedDuration,
      // A suggestion is only a guide; the last-minute warning needs the
      // length the recorder actually stops at.
      hardLimit: widget.limit,
      questionNumber: widget.questionNumber,
      questionCount: widget.questionCount,
      // Same guards as the Android actions: a stale tap must not start a new
      // take or save one that is still recording.
      onTogglePause: () async {
        final state = _recordingService.state.value;
        if (!mounted || !(state.isRecording || state.isPaused)) return;
        await _recordingService.record();
      },
      onSave: () async {
        if (!mounted || !_recordingService.state.value.hasCompletedTake) return;
        await save();
      },
    )..attach();
    _recordingService.state.addListener(_syncLiveActivity);
    _liveUpdate = RecordingLiveUpdateService(
      onPause: () => _onLiveUpdateAction(pause: true),
      onResume: () => _onLiveUpdateAction(pause: false),
      onSave: () {
        if (mounted && _recordingService.state.value.hasCompletedTake) {
          unawaited(save());
        }
      },
      onRecordAgain: () {
        final state = _recordingService.state.value;
        final idle = !state.isRecording && !state.isPaused && !state.hasTake;
        if (mounted && idle) unawaited(record());
      },
    );
    _recordingService.state.addListener(_syncLiveUpdate);
    WidgetsBinding.instance.addObserver(this);
    _loadRive();
    super.initState();
  }

  void _syncLiveActivity() =>
      unawaited(_liveActivity.sync(_recordingService.state.value));

  /// Whether Fabla is on screen. Outcomes the sheet already shows ("Saved",
  /// "Recording stopped") only get a notification when it isn't.
  static bool get _appInForeground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  /// Null when there is nothing to show: no take, or one that was discarded.
  /// "Saved" is not derived here: the state can't tell a saved take from a
  /// discarded one, so [save] posts it.
  static RecordingLiveUpdatePhase? _phaseOf(AudioRecordingState state) {
    if (state.isRecording) return RecordingLiveUpdatePhase.recording;
    if (state.isPaused) {
      if (state.microphoneUnavailable) {
        return RecordingLiveUpdatePhase.couldNotResume;
      }
      return state.isInterrupted
          ? RecordingLiveUpdatePhase.pausedByCall
          : RecordingLiveUpdatePhase.paused;
    }
    if (state.hasCompletedTake) return RecordingLiveUpdatePhase.readyToSave;
    if (state.takeWasEmpty && !_appInForeground) {
      return RecordingLiveUpdatePhase.recordingStopped;
    }
    return null;
  }

  /// "Saved" and "Recording stopped" outlive the sheet: they report how the
  /// take ended, so closing the sheet must not take them down.
  bool get _showingFinalNotice =>
      _liveUpdatePhase == RecordingLiveUpdatePhase.saved ||
      _liveUpdatePhase == RecordingLiveUpdatePhase.recordingStopped;

  void _syncLiveUpdate() {
    final state = _recordingService.state.value;
    _pushLiveUpdate(_phaseOf(state), state.elapsed);
  }

  void _pushLiveUpdate(RecordingLiveUpdatePhase? phase, Duration elapsed) {
    if (phase == _liveUpdatePhase) return;
    _liveUpdatePhase = phase;

    if (phase == null) {
      unawaited(_liveUpdate.hide());
      return;
    }

    unawaited(_liveUpdate.show(
      elapsed: elapsed,
      phase: phase,
      // Same length the in-app timer and bar measure against.
      limit: _displayedDuration,
      questionNumber: widget.questionNumber,
      questionCount: widget.questionCount,
    ));
  }

  /// Pause/Resume tapped on the notification. `record()` toggles, so check
  /// the take is in the state the button was drawn for: a stale tap must not
  /// flip it the other way.
  void _onLiveUpdateAction({required bool pause}) {
    if (!mounted) return;
    final state = _recordingService.state.value;
    if (pause ? !state.isRecording : !state.isPaused) return;
    unawaited(_recordingService.record());
  }

  Future<void> _loadRive() async {
    final file = await r.File.asset(
      'assets/animations/onboarding/floats_in.riv',
      riveFactory: r.Factory.rive,
    );

    if (!mounted) {
      file?.dispose();
      return;
    }

    if (file != null) {
      final controller = r.RiveWidgetController(
        file,
        stateMachineSelector: r.StateMachineSelector.byName('Animation_12'),
      );
      setState(() {
        _riveFile = file;
        _riveController = controller;
        animationHeight = controller.artboard.height;
      });
    }
  }

  @override
  void dispose() {
    // Fire-and-forget: the teardown inside awaits platform calls, and the
    // service marks itself spent synchronously so nothing it publishes can
    // reach this modal afterwards.
    _recordingService.state.removeListener(_syncLiveActivity);
    _liveActivity.detach();
    unawaited(_liveActivity.end());
    _recordingService.state.removeListener(_syncLiveUpdate);
    if (!_showingFinalNotice) unawaited(_liveUpdate.hide());
    unawaited(_recordingService.dispose());
    _riveController?.dispose();
    _riveFile?.dispose();
    scrollController.dispose();
    _erase.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final textScaleFactor = MediaQuery.of(context).textScaler.scale(1.0);

    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        width: width,
        height: textScaleFactor >= 1.8
            ? MediaQuery.of(context).size.height * 1
            : textScaleFactor >= 1.2
                ? MediaQuery.of(context).size.height * .85
                : MediaQuery.of(context).size.height * .75,
        decoration: const BoxDecoration(
          color: Color(0xFFF3F3F3),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(24),
            topRight: Radius.circular(24),
          ),
        ),
        child: ValueListenableBuilder<AudioRecordingState>(
          valueListenable: _recordingService.state,
          builder: (context, recordingState, _) => PopScope(
            // Android back goes through the same question as the close button,
            // so a finished take is never dropped without the participant
            // choosing to.
            canPop: !recordingState.hasCompletedTake,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) unawaited(_closeSheet());
            },
            child: Column(
              children: [
                // Close Modal Button
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      GestureDetector(
                        //setting the tap to null when recording is on to avoid accidental closes
                        onTap: recordingState.isRecording
                            ? null
                            : () => unawaited(_closeSheet()),
                        child: Icon(
                          applyTextScaling: true,
                          CupertinoIcons.clear_circled_solid,
                          size: 32,
                          color: CustomColors.textSecondaryContent,
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(child: questionAndHints(recordingState)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget questionAndHints(AudioRecordingState recordingState) {
    final width = MediaQuery.of(context).size.width;
    final isCompleted = recordingState.hasCompletedTake;

    return LayoutBuilder(builder: (context, constraints) {
      return Column(
        children: [
          // Scrollable content
          Expanded(
            child: SingleChildScrollView(
              controller: scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: _sheetBody(recordingState),
            ),
          ),

          // Fixed bottom recording controls
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 16.0, vertical: 20.0),
            color: CustomColors.productNormal,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.start,
                  children: [
                    Text(
                      textScaler: getAdaptiveTextScaler(context),
                      recordingState.isPaused
                          ? "Resume Recording"
                          : recordingState.isRecording
                              ? "Recording"
                              : isCompleted
                                  ? "Save Recording"
                                  : "Start Recording",
                      style: CustomTypography().custom(
                        color: CustomColors.fillWhite,
                        fontWeight: FontWeight.w500,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                SizedBox(height: 42, width: width, child: waveForm()),
                const SizedBox(height: 5),
                progressBar(recordingState),
                const SizedBox(height: 15),
                recordingControls(recordingState),
              ],
            ),
          ),
        ],
      );
    });
  }

  /// What fills the sheet above the buttons: the question, or a notice when
  /// something happened to the take that the participant has to act on.
  Widget _sheetBody(AudioRecordingState recordingState) {
    final notice = takeNotice(recordingState);
    if (notice != null) return _sheetNotice(notice.title, notice.body);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.question,
          style: CustomTypography().titleLarge(color: const Color(0xFF000000)),
        ),
        const SizedBox(height: 24),
        Text(
          widget.subtitle ?? "",
          style: CustomTypography().bodyLarge(
            color: CustomColors.textNormalContent,
            weight: FontWeight.w400,
          ),
        ),
        _riveAnimation(),
      ],
    );
  }

  Widget _sheetNotice(String title, String body) {
    // Start-aligned: centered, a title shorter than the line sat indented
    // while the wrapped body ran full width.
    return Column(
      spacing: 10,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: CustomTypography().headlineMedium()),
        Text(body, style: CustomTypography().bodyLarge()),
      ],
    );
  }

  Widget _riveAnimation() {
    final textScaleFactor = MediaQuery.of(context).textScaler.scale(1.0);
    return SizedBox(
      height: 150,
      child: IgnorePointer(
        child: ColorFiltered(
          colorFilter: ColorFilter.mode(
            Color(0xFFACD3FC),
            BlendMode.modulate,
          ),
          child: Transform(
            transform: Matrix4.translationValues(
                -140, textScaleFactor >= 1.6 ? 0 : 20, 0)
              ..multiply(Matrix4.diagonal3Values(-1.0, 1.0, 1.0)),
            alignment: Alignment.center,
            child: _riveController != null
                ? r.RiveWidget(
                    controller: _riveController!,
                    fit: r.Fit.scaleDown,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  /// The duration the timer and the progress bar are measured against.
  Duration get _displayedDuration =>
      widget.suggested != null && widget.suggested!.inMilliseconds > 0
          ? widget.suggested!
          : widget.limit != null && widget.limit!.inMilliseconds > 0
              ? widget.limit!
              : const Duration(minutes: 5);

  Widget recordingTimer(AudioRecordingState recordingState) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Text(
          "${formatDurationtoHHMMSS(recordingState.elapsed)}"
          " / ${formatDurationtoHHMMSS(_displayedDuration)}",
          style: CustomTypography().titleSmall(color: CustomColors.textWhite),
        )
      ],
    );
  }

  Widget progressBar(AudioRecordingState recordingState) {
    // Calculate the total duration for the progress bar
    final totalDuration = _displayedDuration;

    // Calculate progress as a percentage (0.0 to 1.0)
    final progress = totalDuration.inMilliseconds > 0
        ? (recordingState.elapsed.inMilliseconds / totalDuration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;

    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            recordingTimer(recordingState),
          ],
        ),
        const SizedBox(height: 5),
        // Progress bar using LinearProgressIndicator
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(1.0),
            child: LinearProgressIndicator(
              value: progress,
              backgroundColor: CustomColors.grey,
              valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF56BB70)),
              minHeight: 17,
              borderRadius: BorderRadius.circular(6.5),
            ),
          ),
        ),
      ],
    );
  }

  Widget waveForm() {
    final width = MediaQuery.of(context).size.width;

    return CustomWaveform(
      recorder: _recordingService.recorder,
      maxVisibleValues: width ~/ 2,
      maxValue: 40,
      color: CustomColors.fillWhite,
      onErase: _erase,
    );
  }

  /// Main control stays centered; [trailing] sits after [gap] in the remaining
  /// half. At large font scales that half can be too narrow, so the gap and
  /// trailing control scale down together (keeping the circle round) instead of
  /// overflowing.
  Widget _centeredControlRow({
    required Widget center,
    required Widget trailing,
    required double gap,
  }) {
    return Row(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!isCompleted) ...[
                // When stopped initially: Show mic
                if (!recordingState.isRecording && !recordingState.isPaused)
                  Container(
                    height: 68,
                    width: 68,
                    decoration: BoxDecoration(
                      color: CustomColors.fillWhite,
                      borderRadius: BorderRadius.circular(42),
                    ),
                    child: _buildControlButton(
                      icon: Icons.mic,
                      size: 34,
                      onPressed: () => unawaited(record()),
                      color: CustomColors.warningActive,
                    ),
                  )
                else
                  // When recording or paused
                  ...[
                  SizedBox(width: recordingState.isRecording ? 90 : 130),
                  // Stop button
                  Container(
                    height: recordingState.isPaused ? 40 : 68,
                    width: recordingState.isPaused ? 40 : 68,
                    decoration: BoxDecoration(
                      color: CustomColors.fillWhite,
                      borderRadius: BorderRadius.circular(42),
                    ),
                    child: _buildControlButton(
                      icon: CupertinoIcons.stop_fill,
                      size: recordingState.isPaused ? 24 : 34,
                      onPressed:
                          recordingState.elapsed < const Duration(seconds: 1)
                              ? null
                              : () => unawaited(_recordingService.stop()),
                      color: CustomColors.warningActive,
                    ),
                  ),
                  const SizedBox(width: 50),
                  // Pause/Resume (right - swaps size)
                  Container(
                    height: recordingState.isPaused ? 68 : 40,
                    width: recordingState.isPaused ? 68 : 40,
                    decoration: BoxDecoration(
                      color: recordingState.isRecording
                          ? CustomColors.fillWhite
                          : CustomColors.warningActive,
                      borderRadius: BorderRadius.circular(42),
                    ),
                    child: _buildControlButton(
                      icon: recordingState.isPaused
                          ? Icons.mic
                          : CupertinoIcons.pause_fill,
                      color: recordingState.isPaused
                          ? CustomColors.fillWhite
                          : CustomColors.productNormal,
                      size: recordingState.isPaused ? 34 : 24,
                      onPressed: () => unawaited(record()),
                    ),
                  ),
                ],
              ] else ...[
                // Checkmark button (left)
                SizedBox(width: 90),
                Container(
                  height: 68,
                  width: 68,
                  decoration: BoxDecoration(
                    color: CustomColors.fillWhite,
                    borderRadius: BorderRadius.circular(42),
                  ),
                  child: _buildControlButton(
                    icon: CupertinoIcons.checkmark_alt,
                    size: 34,
                    onPressed: () => unawaited(save()),
                    color: CustomColors.productNormal,
                  ),
                ),
                const SizedBox(width: 50),
                // Redo button (right)
                Container(
                  height: 40,
                  width: 40,
                  decoration: BoxDecoration(
                    color: CustomColors.fillWhite,
                    borderRadius: BorderRadius.circular(42),
                  ),
                  child: Transform.rotate(
                    angle: -40 * pi / 180,
                    child: _buildControlButton(
                      icon: CupertinoIcons.refresh_bold,
                      size: 24,
                      onPressed: () => unawaited(redo()),
                      color: CustomColors.productNormal,
                    ),
                  ),
                ),
              ],
            ],
        const Spacer(),
        center,
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [SizedBox(width: gap), trailing],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _circle({
    required double diameter,
    required Color background,
    required Widget child,
  }) {
    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(color: background, shape: BoxShape.circle),
      child: child,
    );
  }

  Widget recordingControls(AudioRecordingState recordingState) {
    final scaler = getAdaptiveTextScaler(context);
    final isPaused = recordingState.isPaused;
    final large = scaler.scale(68);
    final small = scaler.scale(40);
    final gap = scaler.scale(50);

    final Widget content;
    if (recordingState.hasCompletedTake) {
      content = _centeredControlRow(
        gap: gap,
        center: _circle(
          diameter: large,
          background: CustomColors.fillWhite,
          child: _buildControlButton(
            icon: CupertinoIcons.checkmark_alt,
            size: 34,
            onPressed: () => unawaited(save()),
            color: CustomColors.productNormal,
          ),
        ),
        trailing: _circle(
          diameter: small,
          background: CustomColors.fillWhite,
          child: Transform.rotate(
            angle: -40 * pi / 180,
            child: _buildControlButton(
              icon: CupertinoIcons.refresh_bold,
              size: 24,
              onPressed: () => unawaited(redo()),
              color: CustomColors.productNormal,
            ),
          ),
        ),
      );
    } else if (!recordingState.isRecording && !isPaused) {
      content = Center(
        child: _circle(
          diameter: large,
          background: CustomColors.fillWhite,
          child: _buildControlButton(
            icon: Icons.mic,
            size: 34,
            onPressed: () => unawaited(record()),
            color: CustomColors.warningActive,
          ),
        ),
      );
    } else {
      content = _centeredControlRow(
        gap: gap,
        center: _circle(
          diameter: isPaused ? small : large,
          background: CustomColors.fillWhite,
          child: _buildControlButton(
            icon: CupertinoIcons.stop_fill,
            size: isPaused ? 24 : 34,
            // Disabled until at least 1 second is recorded (#1072).
            onPressed: recordingState.elapsed < const Duration(seconds: 1)
                ? null
                : () => unawaited(_recordingService.stop()),
            color: CustomColors.warningActive,
          ),
        ),
        trailing: _circle(
          diameter: isPaused ? large : small,
          background:
              isPaused ? CustomColors.warningActive : CustomColors.fillWhite,
          child: _buildControlButton(
            icon: isPaused ? Icons.mic : CupertinoIcons.pause_fill,
            size: isPaused ? 34 : 24,
            color:
                isPaused ? CustomColors.fillWhite : CustomColors.productNormal,
            onPressed: () => unawaited(record()),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16.0),
      child: content,
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required VoidCallback? onPressed,
    required int size,
    required color,
  }) {
    return IconButton(
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: getAdaptiveTextScaler(context).scale(size.toDouble()),
        color: color,
      ),
    );
  }

  /// Starts, pauses, or resumes the take behind the record control.
  ///
  /// The microphone is secured here rather than inside the service so the
  /// refusal case stays a UI decision.
  Future<void> record() async {
    //TODO:: add a show permission error when recorder has no permission
    final hasPermission = await _recordingService.ensureMicrophonePermission();
    if (!hasPermission || !mounted) return;

    //Check if scroll controller is already at the bottom
    if (scrollController.hasClients) {
      scrollController.animateTo(
        scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeIn,
      );
    }

    await _recordingService.record();
  }

  /// Closes the sheet, first asking whether to save a finished take.
  ///
  /// A finished take is sitting on disk with no row behind it until the
  /// participant saves it, and closing used to leave it there unreferenced. Dismissing the question keeps the sheet open.
  Future<void> _closeSheet() async {
    if (!mounted || _completingTake) return;

    if (!_recordingService.state.value.hasCompletedTake) {
      Navigator.pop(context);
      return;
    }

    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => ExitPopUp(
        confirmText: "Discard Recording",
        cancelText: "Save Recording",
        content: [
          Text(
            textScaler: getAdaptiveTextScaler(context),
            "Save your recording?",
            style: CustomTypography().headlineMedium(),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          Text(
            textScaler: getAdaptiveTextScaler(context),
            "If you close without saving, this recording will be lost.",
            style: CustomTypography().bodyLarge(),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );

    if (!mounted || discard == null) return;

    // save() closes the sheet itself once the answer is written.
    if (!discard) return save();

    await _recordingService.discardTake();

    if (mounted) Navigator.pop(context);
  }

  /// Confirms the redo, then throws the take away and records a fresh one.
  Future<void> redo() async {
    if (!mounted || _completingTake) return;
    _completingTake = true;

    try {
      final showDialogResult = await showDialog<bool>(
        context: context,
        builder: (context) => const RedoPopUp(),
      );

      if (showDialogResult != true) return;

      await _recordingService.discardTake();

      if (!mounted) return;

      _erase.value = !_erase.value;

      await Future.delayed(const Duration(milliseconds: 150));

      if (!mounted) return;

      await record();

      if (!mounted) return;

      _erase.value = !_erase.value;
    } finally {
      _completingTake = false;
    }
  }

  /// Hands the captured answer to [BottomRecordingModal.onSave] and closes.
  ///
  /// Also the handler for a take that ran out its limit, so it tolerates
  /// being reached with nothing to save. The service has already reported and
  /// reset an empty or failed take; what is left here is the participant-facing
  /// half — persist the path, or stay open so they can record again.
  Future<void> save() async {
    if (!mounted || _completingTake) return;
    _completingTake = true;
    var saved = false;
    _liveActivity.holdForSave();

    // Read before saving: the save resets the take.
    final kept = _recordingService.state.value.elapsed;

    try {
      final result = await _recordingService.save();

      if (!mounted) return;

      switch (result.outcome) {
        case RecordingSaveOutcome.saved:
          widget.onSave?.call(basePath(result.path!));
          saved = true;
          unawaited(_liveActivity.saved());
          // Saved from the shade, or by the limit with the app away.
          if (!_appInForeground) {
            _pushLiveUpdate(RecordingLiveUpdatePhase.saved, kept);
          }
          if (mounted) Navigator.pop(context);
          break;
        case RecordingSaveOutcome.emptyFile:
          // Drop the waveform of the take that produced no audio, so the
          // participant is not recording over someone else's bars.
          _erase.value = !_erase.value;
          break;
        case RecordingSaveOutcome.nothingRecorded:
          break;
        case RecordingSaveOutcome.failed:
          _trackFailedSave();
          break;
      }
    } catch (e, s) {
      // onSave writes the answer away, so a throw from it lands here.
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'save() failed',
      );

      _trackFailedSave();
    } finally {
      _completingTake = false;
      if (!saved) unawaited(_liveActivity.releaseHold());
    }
  }

  void _trackFailedSave() {
    PendoService.track(
      "Failed to Save Audio",
      {
        "study_date": "${DateTime.now()}",
        "prompt_number": "${widget.promptId + 1}",
      },
    );
  }
}

String basePath(String path) {
  final parts = p.split(path);
  return parts.sublist(parts.length - 2).join(p.separator);
}

/// The notice the recording sheet shows in place of the question, or `null`
/// when nothing happened to the take that the participant has to act on.
///
/// The order settles which one wins when more than one flag is set. A join
/// that failed comes first, because the participant has to know their audio
/// is safe before anything else. A refused microphone comes before the
/// interruption, because tapping resume while a call still holds the
/// microphone is refused again, and the notice has to say to wait.
({String title, String body})? takeNotice(AudioRecordingState state) {
  // iOS only: the take was recorded in pieces around an interruption, and
  // they could not be put back together.
  if (state.joinFailed) {
    return (
      title: "We couldn't finish your recording",
      body: "Your recording is safe. Tap the stop button to try again.",
    );
  }

  // A take that never began, or could not resume, because another app still
  // holds the microphone. Tapping again straight away would be refused the
  // same way.
  if (state.microphoneUnavailable) {
    return (
      title: "The microphone is busy",
      body: "Another app, like a phone call, is using the microphone. "
          "When it has finished, tap the record button to try again.",
    );
  }

  if (state.isInterrupted) {
    return (
      title: "Recording Interrupted,",
      body: "Tap the resume button to continue recording",
    );
  }

  // A take that ended with no audio behind it. Without this the sheet just
  // resets to 00:00, which looks like a tap that did not register, so the
  // participant records the same answer again and loses it the same way.
  if (state.takeWasEmpty) {
    return (
      title: "No audio was recorded",
      body: "Something stopped the microphone from picking you up. "
          "Tap the record button to try again.",
    );
  }

  return null;
}

class BottomTextModal extends StatefulWidget {
  final PromptModel prompt;
  final String question;
  final String? hint;
  final int? index;
  final ValueChanged<String?>? onSave;
  final ScrollController scrollController;

  const BottomTextModal(
      {super.key,
      required this.prompt,
      required this.question,
      this.hint,
      required this.index,
      required this.onSave,
      required this.scrollController});

  @override
  State<BottomTextModal> createState() => _BottomTextModalState();
}

class _BottomTextModalState extends State<BottomTextModal>
    with WidgetsBindingObserver {
  late TextEditingController textController;
  late GlobalKey fieldKey;
  late FocusNode textFocusNode;

  late OverlayEntry? _overlayEntry;
  double keyboardHeight = 0;

  bool disabled = true;

  //Animation
  r.File? _riveFile;
  r.RiveWidgetController? _riveController;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    textFocusNode = FocusNode();
    _loadRiveText();
    if (widget.index != null) {
      textController = TextEditingController(
          text: widget.prompt.answer?.response?.elementAtOrNull(widget.index!));
    } else {
      textController = TextEditingController();
    }
    textController.addListener(() {
      if (mounted) {
        setState(() {
          disabled = textController.text.isEmpty;
        });
      }
    });
    if (mounted) {
      setState(() {
        disabled = textController.text.isEmpty;
      });
    }

    fieldKey = GlobalKey();
    _overlayEntry = null;
    super.initState();
  }

  Future<void> _loadRiveText() async {
    final file = await r.File.asset(
      'assets/animations/ghosts.riv',
      riveFactory: r.Factory.rive,
    );

    if (!mounted) {
      file?.dispose();
      return;
    }

    if (file != null) {
      final controller = r.RiveWidgetController(
        file,
        stateMachineSelector: r.StateMachineSelector.byName('Ghosts'),
      );
      setState(() {
        _riveFile = file;
        _riveController = controller;
      });
      Future.delayed(const Duration(milliseconds: 10), () {
        final searchingOne = controller.stateMachine.trigger('Searching_1');
        if (searchingOne != null && mounted) {
          searchingOne.fire();
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    textController.dispose();
    _riveController?.dispose();
    _riveFile?.dispose();
    hideOverlay();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (mounted) {
      final size = View.of(context).viewInsets.bottom;
      final wasKeyboardVisible = keyboardHeight > 0;
      final isKeyboardVisible = size > 0;

      if (size > 0 && checkDevice()) {
        showOverlay(context);
      } else {
        hideOverlay();
      }

      setState(() {
        keyboardHeight = size;
      });

      if (!wasKeyboardVisible && isKeyboardVisible && textFocusNode.hasFocus) {
        _scrollToTextField();
      }
    }
    super.didChangeMetrics();
  }

  bool checkDevice() {
    if (Platform.isIOS) {
      return true;
    }
    return false;
  }

  showOverlay(BuildContext context) {
    if (_overlayEntry != null) return;
    OverlayState overlayState = Overlay.of(context);
    _overlayEntry = OverlayEntry(
        builder: (context) => Positioned(
            bottom: MediaQuery.of(context).viewInsets.bottom,
            left: 0,
            right: 0,
            child: const CustomKeyboardOverlay()));
    overlayState.insert(_overlayEntry!);
  }

  hideOverlay() {
    if (_overlayEntry != null) {
      _overlayEntry?.remove();
      _overlayEntry = null;
    }
  }

  void _scrollToTextField() {
    if (fieldKey.currentContext != null && mounted) {
      Future.delayed(const Duration(milliseconds: 300), () {
        widget.scrollController.animateTo(
            widget.scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Container(
        height: screenHeight * 0.95,
        width: width,
        decoration: const BoxDecoration(
          color: Color(0xFFF3F3F3),
          borderRadius: BorderRadius.only(
              topLeft: Radius.circular(14), topRight: Radius.circular(14)),
        ),
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  controller: widget.scrollController,
                  child: Column(
                    children: [
                      questionAndHints(),
                      const SizedBox(height: 16),
                      responseField(),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(32, 16, 32, 16),
                child: SafeArea(top: false, child: saveButton()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget questionAndHints() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(
            height: 26,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: const Icon(
                  applyTextScaling: true,
                  CupertinoIcons.clear_circled_solid,
                  size: 26,
                  color: CustomColors.textSecondaryContent,
                ),
              )
            ],
          ),
          const SizedBox(
            height: 16,
          ),
          WordSafeText(
            widget.question,
            style: CustomTypography().titleLarge(),
          ),
          const SizedBox(
            height: 32,
          ),
          SizedBox(
            height: getAdaptiveTextScaler(context).scale(100),
            width: getAdaptiveTextScaler(context).scale(100),
            child: _riveController != null
                ? r.RiveWidget(controller: _riveController!)
                : const SizedBox.shrink(),
          ),
          const SizedBox(
            height: 16,
          ),
          widget.hint != null && widget.hint!.isNotEmpty
              ? WordSafeText(
                  widget.hint!,
                  style: CustomTypography().body(),
                )
              : SizedBox.shrink(),
          // CustomOutlineButton(
          //   onClick: () => {},
          //   color: CustomColors.productNormal,
          //   backgroundColor: CustomColors.fillWhite,
          //   children: Wrap(
          //     crossAxisAlignment: WrapCrossAlignment.center,
          //     children: [
          //       Text(
          //         "Try A Hint",
          //         style: CustomTypography()
          //             .button(color: CustomColors.productNormal),
          //       ),
          //       const SizedBox(width: 8),
          //       Image.asset(
          //         "assets/images/star.png",
          //         height: 16,
          //         width: 16,
          //       )
          //     ],
          //   ),
          // ),
        ],
      ),
    );
  }

  Widget responseField() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: TextField(
        key: fieldKey,
        focusNode: textFocusNode,
        controller: textController,
        maxLines: 5,
        scrollPadding: const EdgeInsets.only(bottom: 96),
        cursorColor: CustomColors.productNormal,
        style: CustomTypography().bodyLarge(),
        decoration: InputDecoration(
          hintText: "Type your response here",
          hintStyle: CustomTypography()
              .bodyLarge(color: CustomColors.textSecondaryContent),
          enabledBorder: OutlineInputBorder(
              borderSide: const BorderSide(
                  width: 1, color: CustomColors.productBorderNormal),
              borderRadius: BorderRadius.circular(11)),
          border: OutlineInputBorder(
              borderSide: const BorderSide(
                  width: 1, color: CustomColors.productBorderNormal),
              borderRadius: BorderRadius.circular(11)),
          contentPadding: const EdgeInsets.all(16),
          fillColor: CustomColors.fillWhite,
          filled: true,
          focusColor: CustomColors.productBorderActive,
          focusedBorder: OutlineInputBorder(
            borderSide: BorderSide(
                width: getAdaptiveTextScaler(context).scale(1),
                color: CustomColors.productBorderActive),
            borderRadius: BorderRadius.circular(11),
          ),
        ),
      ),
    );
  }

  Widget saveButton() {
    return CustomOutlineButton(
      onClick: () => {
        if (!disabled)
          {
            widget.onSave?.call(textController.text),
            Navigator.pop(context),
          }
      },
      color: !disabled ? CustomColors.textWhite : CustomColors.fillDisabled,
      backgroundColor:
          !disabled ? CustomColors.productNormal : CustomColors.fillDisabled,
      children: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            "OK",
            style: CustomTypography().button(
              color: !disabled ? CustomColors.textWhite : CustomColors.greyDark,
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            applyTextScaling: true,
            CupertinoIcons.checkmark_alt,
            color: !disabled ? CustomColors.textWhite : CustomColors.greyDark,
            size: 20,
          ),
        ],
      ),
    );
  }
}

/// Bottom Modal for when the user has successfull answered a prompt.
class BottomSuccessModal extends StatelessWidget {
  final VoidCallback? onNextQuestionClicked;
  final VoidCallback? previousPage;
  final String text;

  const BottomSuccessModal(
      {super.key,
      this.previousPage,
      this.onNextQuestionClicked,
      required this.text});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return SizedBox(
      child: Container(
          constraints: const BoxConstraints.tightFor(),
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 34),
          width: width,
          decoration: const BoxDecoration(
            color: CustomColors.productLightBackground,
          ),
          child: Wrap(
            children: [
              Column(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          CustomIcons.checkCircle,
                          color: CustomColors.productNormalActive,
                        ),
                        const SizedBox(
                          width: 5,
                        ),
                        Text("Great!",
                            style: CustomTypography().headlineMedium(
                                color: CustomColors.productNormalActive)),
                      ],
                    ),
                    const SizedBox(
                      height: 12,
                    ),
                    Text(
                      "Your response has been automatically saved.",
                      style: CustomTypography()
                          .body(color: CustomColors.productNormalActive),
                    ),
                    const SizedBox(
                      height: 24,
                    ),
                    Row(
                      children: [
                        CustomElevatedIconButton(
                          onClick: () {
                            Navigator.pop(context);
                            previousPage?.call();
                          },
                          icon: Icons.arrow_back,
                          //iconSize: 25.0,
                          iconColor: CustomColors.productNormal,
                          color: CustomColors.fillNormal,
                          shadowColor: Colors.transparent,
                          border: Border.all(
                            color: CustomColors.productBorderNormal,
                            width: 2,
                          ),
                        ),
                        const SizedBox(
                          width: 12,
                        ),
                        Expanded(
                          flex: 4,
                          child: Padding(
                            padding: const EdgeInsets.all(0.0),
                            child: CustomFlatButton(
                              onClick: () {
                                Navigator.pop(context);
                                onNextQuestionClicked?.call();
                              },
                              text: text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ]),
            ],
          )),
    );
  }
}

/// Bottom modal for error
class BottomErrorModal extends StatelessWidget {
  const BottomErrorModal({super.key});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return SizedBox(
      child: Container(
          constraints: const BoxConstraints.tightFor(),
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 34),
          width: width,
          decoration: const BoxDecoration(
            color: CustomColors.warningFill,
          ),
          child: Wrap(
            children: [
              Column(
                  mainAxisSize: MainAxisSize.max,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          CustomIcons.cancel,
                          color: CustomColors.warningActive,
                        ),
                        const SizedBox(
                          width: 5,
                        ),
                        Text("Error",
                            style: CustomTypography().headlineMedium(
                                color: CustomColors.warningActive)),
                      ],
                    ),
                    const SizedBox(
                      height: 12,
                    ),
                    Text("We didn’t detect your answer.",
                        style: CustomTypography()
                            .body(color: CustomColors.warningActive)),
                    const SizedBox(
                      height: 24,
                    ),
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: CustomElevatedButton(
                            onClick: () => Navigator.pop(context),
                            text: "Try Again",
                            color: CustomColors.warningActive,
                          ),
                        ),
                        const SizedBox(
                          width: 12,
                        ),
                        Expanded(
                          child: CustomElevatedIconButton(
                            icon: Icons.help_outline_rounded,
                            onClick: null,
                            color: CustomColors.warningFill,
                            shadowColor: const Color(0xFFC72C1E),
                            iconColor: CustomColors.warningActive,
                            border: Border.all(
                                color: CustomColors.warningActive, width: 1),
                            elevation: 2.5,
                          ),
                        )
                      ],
                    ),
                  ]),
            ],
          )),
    );
  }
}

class BottomWebViewModal extends StatefulWidget {
  final String url;
  final void Function(String) respond;
  final int diaryId;
  final int promptId;
  const BottomWebViewModal(
      {super.key,
      required this.url,
      required this.respond,
      required this.diaryId,
      required this.promptId});

  @override
  State<BottomWebViewModal> createState() => _BottomWebViewModalState();
}

class _BottomWebViewModalState extends State<BottomWebViewModal> {
  late DateTime start;
  late DateTime end;
  bool? completed = false;
  late String errorText;
  final _webViewKey = GlobalKey<CustomWebViewWidgetState>();

  @override
  void initState() {
    start = DateTime.now();
    super.initState();
    // Track when the webview modal is first opened.
    _track({'event': 'webview_opened'});
  }

  // Properties shared across all Pendo track calls.
  // All three events fire under the single 'Webview Survey' event name;
  // the 'event' key in each call distinguishes them in Pendo queries.
  Map<String, dynamic> _baseProperties() => {
        'datetime': DateTime.now().toIso8601String(),
        'survey_url': widget.url,
        // True when a platform-specific JS detector is active (Qualtrics/REDCap).
        // False for the default passthrough, where detection is not meaningful.
        'js_injected': isKnownSurveyPlatform(widget.url),
        'prompt_id': widget.promptId,
        'diary_id': widget.diaryId,
      };

  int get _timeInSurveySeconds => DateTime.now().difference(start).inSeconds;

  void _track(Map<String, dynamic> properties) {
    PendoService.track('Webview Survey', {..._baseProperties(), ...properties});
  }

  // Maps (button, action, end_string_present) to an after-label for Pendo.
  // Returns null when end is null (unknown platform) — keeps the label column
  // clean rather than producing misleading states.
  //
  // finish + yes + end → detection_submission   finish + yes + no end → failed_skipped
  // finish + no  + end → detection_return        finish + no  + no end → failed_continued
  // close + yes + end → detection_exit           close + yes + no end → unknown_exit
  // close + no  + end → detection_exitattempt    close + no  + no end → unknown_return
  String? _afterLabel(String button, String action, bool? end) {
    if (end == null) return null;
    if (button == 'finish') {
      if (action == 'yes') {
        return end ? 'detection_submission' : 'failed_skipped';
      }
      return end ? 'detection_return' : 'failed_continued';
    }
    if (button == 'close') {
      if (action == 'yes') return end ? 'detection_exit' : 'unknown_exit';
      return end ? 'detection_exitattempt' : 'unknown_return';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: Color(0xFFF3F3F3),
        borderRadius: BorderRadius.only(
            topLeft: Radius.circular(14), topRight: Radius.circular(14)),
      ),
      child: Column(
        children: [
          const SizedBox(
            height: 26,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GestureDetector(
                  onTap: () => exit(),
                  child: const Icon(
                    applyTextScaling: true,
                    CupertinoIcons.clear_circled_solid,
                    size: 26,
                    color: CustomColors.textSecondaryContent,
                  ),
                )
              ],
            ),
          ),
          Expanded(
              child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Container(
              width: width,
              color: CustomColors.greyTrack,
              child: CustomWebViewWidget(
                key: _webViewKey,
                url: widget.url,
                errorText: (value) => setState(() => errorText = value),
                onComplete: (value) {
                  setState(() {
                    completed = value;

                    if (completed == null) {
                      save();
                    }
                  });
                },
              ),
            ),
          )),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: CustomFlatButton(
              isDisabled: (completed == false),
              onClick: () => popUp(),
              text: "Finish",
            ),
          )
        ],
      ),
    );
  }

  popUp() async {
    // Snapshot end-string before the dialog opens — the page is still visible
    // and hasn't changed yet, so this reflects the true completion state.
    final endPresent = await _webViewKey.currentState?.checkEndString();
    if (!mounted) return;

    // onYes/onSkip only close the dialog with a result — tracking and save()
    // happen after showDialog resolves to avoid save()'s Navigator.pop()
    // dismissing the dialog early and causing showDialog to return null,
    // which would incorrectly trigger the 'no' branch below.
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => CompletedPopUp(
        title: "Have you completed the survey?",
        onYes: (ctx) => Navigator.pop(ctx, true),
        onSkip: (ctx) {
          errorText = "survey skipped";
          completed = null;
          Navigator.pop(ctx, false);
        },
      ),
    );

    if (result == true && mounted) {
      _track({
        'event': 'webview_finish',
        'time_in_survey_seconds': _timeInSurveySeconds,
        'action': 'yes',
        'end_string_present': endPresent,
        'after_label': _afterLabel('finish', 'yes', endPresent),
      });
      save();
    } else if (result == false && completed == null && mounted) {
      // skip path
      _track({
        'event': 'webview_finish',
        'time_in_survey_seconds': _timeInSurveySeconds,
        'action': 'skip',
        'end_string_present': endPresent,
        'after_label': _afterLabel('finish', 'no', endPresent),
      });
      save();
    } else if (mounted) {
      _track({
        'event': 'webview_finish',
        'time_in_survey_seconds': _timeInSurveySeconds,
        'action': 'no',
        'end_string_present': endPresent,
        'after_label': _afterLabel('finish', 'no', endPresent),
      });
      // setState(() => completed = false); //! Commented out not to reset the end of survey detection
      _webViewKey.currentState?.resetSurvey();
    }
  }

  exit() async {
    // Snapshot end-string before the dialog opens — same reasoning as popUp().
    final endPresent = await _webViewKey.currentState?.checkEndString();
    if (!mounted) return;

    final results = await showDialog<bool>(
        context: context,
        builder: (context) => ExitPopUp(
              confirmText: "Yes, Leave Survey",
              content: [
                Text(
                  textScaler: getAdaptiveTextScaler(context),
                  "Exit Survey?",
                  style: CustomTypography().headlineMedium(),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                Text(
                    textScaler: getAdaptiveTextScaler(context),
                    "If you exit, your progress will not be saved.",
                    style: CustomTypography().bodyLarge(),
                    textAlign: TextAlign.center),
              ],
            ));

    final action = results == true ? 'yes' : 'no';
    _track({
      'event': 'webview_close',
      'time_in_survey_seconds': _timeInSurveySeconds,
      'action': action,
      'end_string_present': endPresent,
      'after_label': _afterLabel('close', action, endPresent),
    });

    if (results == true && mounted) Navigator.pop(context);
  }

  save() {
    end = DateTime.now();
    if (completed == null) {
      widget.respond("Item was skipped due to: $errorText");
    } else {
      widget.respond("Start: $start | End: $end");
    }
    Navigator.pop(context);
  }
}

class BottomCameraModal extends StatefulWidget {
  final void Function(String p, [String? type]) respond;
  final PromptModel prompt;
  final bool isImage;
  const BottomCameraModal(
      {super.key,
      required this.respond,
      required this.prompt,
      this.isImage = true});

  @override
  State<BottomCameraModal> createState() => _BottomCameraModalState();
}

class _BottomCameraModalState extends State<BottomCameraModal> {
  late CameraController controller;
  IconData flashIcon = CupertinoIcons.bolt_badge_a_fill;

  XFile? file;

  // Video Recording
  Timer? _timer;
  Duration elapsed = const Duration();
  // "" Playback
  VideoPlayerController? videoController;
  bool videoPlaying = false;

  double feedHeight = 0;
  double feedWidth = 0;

  @override
  void initState() {
    controller = CameraController(
      cameras[0],
      ResolutionPreset.high,
    );
    cameraInit();
    _loadRive();
    super.initState();
  }

  @override
  dispose() {
    _searchingOne?.dispose();
    _riveController?.dispose();
    _riveFile?.dispose();
    controller.dispose();
    super.dispose();
  }

  //Animation
  r.File? _riveFile;
  r.RiveWidgetController? _riveController;
  r.TriggerInput? _searchingOne;

  Future<void> _loadRive() async {
    final file = await r.File.asset(
      'assets/animations/ghosts.riv',
      riveFactory: r.Factory.rive,
    );

    if (!mounted) {
      file?.dispose();
      return;
    }

    if (file != null) {
      final controller = r.RiveWidgetController(
        file,
        stateMachineSelector: r.StateMachineSelector.byName('Ghosts'),
      );
      setState(() {
        _riveFile = file;
        _riveController = controller;
        _searchingOne = controller.stateMachine.trigger('Searching_1');
      });
      Future.delayed(const Duration(milliseconds: 10), () {
        if (mounted) _searchingOne?.fire();
      });
    }
  }

  cameraInit() async {
    // If the controller is updated then update the UI.
    controller.addListener(() {
      if (mounted) {
        setState(() {
          if (controller.value.previewSize != null) {
            // Reversed for portrait
            feedWidth = controller.value.previewSize!.height / 3;
            feedHeight = controller.value.previewSize!.width / 3;
          }
        });
      }
      if (controller.value.hasError) {
        dev.log('Camera error ${controller.value.errorDescription}');
      }
    });
    try {
      await controller.initialize();
    } on CameraException catch (e) {
      switch (e.code) {
        case 'CameraAccessDenied':
          dev.log('You have denied camera access.');
        case 'CameraAccessDeniedWithoutPrompt':
          // iOS only
          dev.log('Please go to Settings app to enable camera access.');
        case 'CameraAccessRestricted':
          // iOS only
          dev.log('Camera access is restricted.');
        case 'AudioAccessDenied':
          dev.log('You have denied audio access.');
        case 'AudioAccessDeniedWithoutPrompt':
          // iOS only
          dev.log('Please go to Settings app to enable audio access.');
        case 'AudioAccessRestricted':
          // iOS only
          dev.log('Audio access is restricted.');
        default:
          dev.log(e.toString());
          break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: Color(0xFFF3F3F3),
        borderRadius: BorderRadius.only(
            topLeft: Radius.circular(14), topRight: Radius.circular(14)),
      ),
      child: Column(
        children: [
          const SizedBox(
            height: 32,
          ),
          // Close Modal Button
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: const Icon(
                    applyTextScaling: true,
                    CupertinoIcons.clear_circled_solid,
                    size: 26,
                    color: CustomColors.textSecondaryContent,
                  ),
                )
              ],
            ),
          ),
          Expanded(
            child: questionAndHints(),
          ),
        ],
      ),
    );
  }

  Widget questionAndHints() {
    final width = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    return LayoutBuilder(builder: (context, constraints) {
      return SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WordSafeText(
                      widget.prompt.question,
                      style: CustomTypography().titleLarge(),
                    ),
                    const SizedBox(
                      height: 32,
                    ),
                    SizedBox(
                      height: 100,
                      width: 100,
                      child: _riveController != null
                          ? r.RiveWidget(controller: _riveController!)
                          : const SizedBox.shrink(),
                    ),
                    const SizedBox(
                      height: 16,
                    ),
                    WordSafeText(
                      widget.prompt.subtitle ??
                          "Please chat about only one encounter. Got more to say? We'd love for you to take another entry.",
                      style: CustomTypography().body(),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 32),
              // Recording Controls
              Container(
                width: width,
                padding: const EdgeInsets.all(0),
                color: CustomColors.productNormal,
                child: Column(
                  children: [
                    const SizedBox(height: 16),
                    file != null ? preview() : cameraFeed(),
                    const SizedBox(height: 24),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 36.0),
                      child: file != null
                          ? playbackControls()
                          : widget.isImage
                              ? pictureControls()
                              : recordingControls(),
                    ),
                    SizedBox(
                      height: screenHeight > 850 ? 36 : 24,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget preview() {
    if (file != null) {
      final _file = File(file!.path);
      return Container(
        height: feedHeight,
        width: feedWidth,
        decoration: BoxDecoration(
          color: CustomColors.grey,
          border: GradientBoxBorder(
            gradient:
                LinearGradient(colors: [Color(0xFFABD0FE), Color(0xFF595EF2)]),
            width: 4,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: switch (widget.isImage) {
          true => Image.file(_file),
          false => videoController != null
              ? VideoPreview(controller: videoController!)
              : const SizedBox.shrink(),
        },
      );
    }

    return const SizedBox.shrink();
  }

  Widget cameraFeed() {
    return Container(
      width: feedWidth,
      height: feedHeight,
      decoration: BoxDecoration(
        color: CustomColors.grey,
        border: GradientBoxBorder(
          gradient:
              LinearGradient(colors: [Color(0xFFABD0FE), Color(0xFF595EF2)]),
          width: 4,
        ),
        borderRadius: BorderRadius.circular(4),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: controller.value.isInitialized
            ? Stack(
                children: [
                  Center(
                      child: SizedBox(
                          width: controller.value.previewSize!.height / 3,
                          height: controller.value.previewSize!.width / 3,
                          child: CameraPreview(controller))),

                  // Time
                  elapsed.inMilliseconds > 0
                      ? Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 9.0),
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 90),
                              padding: EdgeInsets.symmetric(horizontal: 9),
                              decoration: ShapeDecoration(
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(4)),
                                  color: controller.value.isRecordingPaused
                                      ? CustomColors.productNormal
                                      : CustomColors.warningActive),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    textScaler: getAdaptiveTextScaler(context),
                                    formatDurationtoHHMMSS(elapsed),
                                    style: CustomTypography().custom(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                        color: CustomColors.textWhite),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink()
                ],
              )
            : SizedBox(
                height: feedHeight,
                width: feedWidth,
              ),
      ),
    );
  }

  Widget pictureControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const SizedBox(width: 50),
        SizedBox(
          height: getAdaptiveTextScaler(context).scale(64),
          width: getAdaptiveTextScaler(context).scale(64),
          child: Material(
            color: Colors.transparent,
            child: Ink(
                decoration: BoxDecoration(
                    border: Border.all(color: CustomColors.fillWhite, width: 5),
                    borderRadius: BorderRadius.circular(68)),
                child: InkWell(
                  key: const Key("capture"),
                  splashColor: CustomColors.fillWhiteShade,
                  borderRadius: BorderRadius.circular(68),
                  onTap: () => capture(),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Container(
                      height: getAdaptiveTextScaler(context).scale(60),
                      width: getAdaptiveTextScaler(context).scale(60),
                      decoration: BoxDecoration(
                          color: CustomColors.fillWhite,
                          borderRadius: BorderRadius.circular(60)),
                    ),
                  ),
                )),
          ),
        ),
        GestureDetector(
          onTap: () => flip(),
          child: Container(
              height: getAdaptiveTextScaler(context).scale(50),
              width: getAdaptiveTextScaler(context).scale(50),
              decoration: BoxDecoration(
                  color: CustomColors.fillWhite,
                  borderRadius: BorderRadius.circular(68)),
              padding: const EdgeInsets.all(4),
              child: SizedBox(
                height: getAdaptiveTextScaler(context).scale(45),
                width: getAdaptiveTextScaler(context).scale(45),
                child: Center(
                  child: Icon(
                    applyTextScaling: true,
                    CupertinoIcons.switch_camera_solid,
                    color: CustomColors.productNormal,
                    size: 25,
                  ),
                ),
              )),
        )
      ],
    );
  }

  /// Scale for the camera control buttons: follows the user's text size, but
  /// never so large that the widest state (68 + 50 + 50, plus a minimum gap)
  /// stops fitting in [maxWidth].
  double _controlScale(double maxWidth,
      {double widestRow = 68.0 + 50.0 + 50.0 + 24.0}) {
    final textScale = getAdaptiveTextScaler(context).scale(1);
    return max(1.0, min(textScale, maxWidth / widestRow));
  }

  Widget recordingControls() {
    return LayoutBuilder(builder: (context, constraints) {
      final s = _controlScale(constraints.maxWidth);
      return SizedBox(
        width: constraints.maxWidth,
        height: 68 * s,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            //Pause
            Visibility(
                visible: controller.value.isRecordingVideo,
                replacement: const SizedBox(width: 50),
                child: GestureDetector(
                    onTap: () => pause(),
                    child: AnimatedContainer(
                        duration: Duration(milliseconds: 100),
                        height: controller.value.isRecordingPaused
                            ? 68 * s
                            : 50 * s,
                        width: controller.value.isRecordingPaused
                            ? 68 * s
                            : 50 * s,
                        decoration: BoxDecoration(
                            color: controller.value.isRecordingPaused
                                ? Colors.transparent
                                : CustomColors.fillWhite,
                            border: Border.all(
                                color: CustomColors.fillWhite, width: 4),
                            borderRadius: BorderRadius.circular(68)),
                        padding: const EdgeInsets.all(4),
                        child: AnimatedSwitcher(
                          duration: Duration(milliseconds: 100),
                          transitionBuilder: (child, animation) {
                            return ScaleTransition(
                                scale: animation, child: child);
                          },
                          child: controller.value.isRecordingPaused
                              ? Container(
                                  key: ValueKey(1),
                                  height: 64 * s,
                                  width: 64 * s,
                                  decoration: BoxDecoration(
                                      color: CustomColors.warningActive,
                                      borderRadius: BorderRadius.circular(60)),
                                )
                              : SizedBox(
                                  key: ValueKey(2),
                                  height: 50 * s,
                                  width: 50 * s,
                                  child: Icon(
                                    Icons.pause_rounded,
                                    color: CustomColors.warningActive,
                                    size: 30 * s,
                                  ),
                                ),
                        )))),

            //Record
            GestureDetector(
              onTap: () => record(),
              child: AnimatedContainer(
                  duration: Duration(milliseconds: 100),
                  height: controller.value.isRecordingPaused ? 50 * s : 64 * s,
                  width: controller.value.isRecordingPaused ? 50 * s : 64 * s,
                  decoration: BoxDecoration(
                      border:
                          Border.all(color: CustomColors.fillWhite, width: 4),
                      borderRadius: BorderRadius.circular(68)),
                  padding: EdgeInsets.all(controller.value.isRecordingPaused
                      ? 10
                      : controller.value.isRecordingVideo
                          ? 15
                          : 4),
                  child: Container(
                    // height: controller.value.isRecordingPaused ? 42 : 50,
                    // width: controller.value.isRecordingPaused ? 42 : 50,
                    decoration: BoxDecoration(
                        color: CustomColors.warningActive,
                        shape: controller.value.isRecordingVideo
                            ? BoxShape.rectangle
                            : BoxShape.circle,
                        borderRadius: controller.value.isRecordingVideo
                            ? BorderRadius.circular(4)
                            : null),
                  )),
            ),
            GestureDetector(
              onTap: () => flip(),
              child: Container(
                  height: 50 * s,
                  width: 50 * s,
                  decoration: BoxDecoration(
                      color: CustomColors.fillWhite,
                      borderRadius: BorderRadius.circular(68)),
                  padding: const EdgeInsets.all(4),
                  child: SizedBox(
                    height: 45 * s,
                    width: 45 * s,
                    child: Center(
                      child: Icon(
                        CupertinoIcons.switch_camera_solid,
                        color: CustomColors.productNormal,
                        size: 25 * s,
                      ),
                    ),
                  )),
            )
          ],
        ),
      );
    });
  }

  Widget playbackControls() {
    const gap = 24.0;
    return LayoutBuilder(builder: (context, constraints) {
      // Side buttons are 50 (13 padding + 24 icon), centre is 64.
      final s = _controlScale(constraints.maxWidth,
          widestRow: 50.0 + 64.0 + 50.0 + gap * 2);

      Widget sideButton(IconData icon, VoidCallback onTap, {Key? key}) {
        return GestureDetector(
          key: key,
          onTap: onTap,
          child: Container(
            height: 50 * s,
            width: 50 * s,
            decoration: BoxDecoration(
                shape: BoxShape.circle, color: CustomColors.fillWhite),
            child: Center(
              child: Icon(
                icon,
                color: CustomColors.productNormalActive,
                size: 24 * s,
              ),
            ),
          ),
        );
      }

      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: gap,
        children: [
          sideButton(CupertinoIcons.arrow_uturn_left, () => redo()),
          widget.isImage
              ? SizedBox(height: 64 * s, width: 64 * s)
              : GestureDetector(
                  onTap: () => play(),
                  child: Container(
                    height: 64 * s,
                    width: 64 * s,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle, color: CustomColors.fillWhite),
                    child: Center(
                      child: Padding(
                        padding:
                            EdgeInsets.only(left: videoPlaying ? 0 : 4 * s),
                        child: Icon(
                          videoPlaying
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_arrow_solid,
                          color: CustomColors.productNormalActive,
                          size: 32 * s,
                        ),
                      ),
                    ),
                  ),
                ),
          sideButton(CupertinoIcons.checkmark_alt, () => save(),
              key: const Key("save")),
        ],
      );
    });
  }

  capture() async {
    if (controller.value.isTakingPicture) return;

    if (mounted) {
      final _file = await controller.takePicture();
      setState(() {
        file = _file;
      });
    }
  }

  Future<String> getFilePath() async {
    final directory = await getApplicationDocumentsDirectory();
    final dir = await Directory(
            p.join(directory.path, widget.isImage ? 'images' : 'videos'))
        .create(recursive: true);
    final now = DateTime.now();
    final fileName =
        '${widget.prompt.id + 1}_${formatDate(now)}${widget.isImage ? ".jpg" : ".mp4"}';
    final filePath = p.join(dir.path, fileName);
    return filePath;
  }

  record() async {
    if (controller.value.isRecordingVideo) {
      stop();
      return;
    }

    await controller.startVideoRecording();
    startTimer();
  }

  // Used to play the video
  play() async {
    if (videoController?.value.isPlaying ?? false) {
      await videoController?.pause();
      if (mounted) {
        setState(() {
          videoPlaying = false;
        });
      }
    } else {
      await videoController?.play();
      if (mounted) {
        setState(() {
          videoPlaying = true;
        });
      }
    }
  }

  save() async {
    try {
      if (file != null) {
        final path = await getFilePath();
        await file!.saveTo(path);
        final name = basePath(path);
        widget.respond(name, widget.isImage ? "image" : "video");
        if (mounted) Navigator.pop(context, true);
      }
    } catch (e) {
      dev.log(e.toString(), name: "Camera Modal - Save");
    }
  }

  redo() async {
    setState(() {
      file = null;
      elapsed = const Duration();
    });
  }

  pause() async {
    if (controller.value.isRecordingVideo &&
        !controller.value.isRecordingPaused) {
      await controller.pauseVideoRecording();
      if (mounted) {
        setState(() {
          stopTimer();
        });
      }
      return;
    }

    await controller.resumeVideoRecording();
    setState(() {
      startTimer();
    });
  }

  stop() async {
    stopTimer();
    final _file = await controller.stopVideoRecording();
    if (mounted) {
      setState(() {
        file = _file;
        videoController = VideoPlayerController.file(File(_file.path));
        videoController?.addListener(() {
          if (mounted) {
            setState(() {
              videoPlaying = videoController?.value.isPlaying ?? false;
            });
          }
        });
      });
    }
  }

  flip() async {
    final currentLensDirection = controller.description.lensDirection;
    CameraDescription lens = cameras[0];

    for (final camera in cameras) {
      if (camera.lensDirection != currentLensDirection) {
        lens = camera;
        break;
      }
    }

    controller.setDescription(lens);
  }

  flash() async {
    final flashes = [FlashMode.auto, FlashMode.always, FlashMode.off];
    final current = controller.value.flashMode;

    // Get the index of the current mode
    int currentIndex = flashes.indexOf(current);

    // Calculate the next index (looping back to 0 if at the end)
    int nextIndex = (currentIndex + 1) % flashes.length;

    final mode = flashes[nextIndex];

    // Set new flash
    try {
      await controller.setFlashMode(mode);
    } catch (e) {
      dev.log("Problem setting flash: $e");
    }

    switch (mode) {
      case FlashMode.auto:
        setState(() {
          flashIcon = CupertinoIcons.bolt_badge_a_fill;
        });
        break;
      case FlashMode.always:
        setState(() {
          flashIcon = CupertinoIcons.bolt_fill;
        });
        break;
      case FlashMode.off:
        setState(() {
          flashIcon = CupertinoIcons.bolt_slash_fill;
        });
        break;
      default:
        setState(() {
          flashIcon = CupertinoIcons.bolt;
        });
        break;
    }
  }

  startTimer() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (value) {
      if (mounted) {
        setState(() {
          elapsed = const Duration(seconds: 1) + elapsed;
        });
      }
    });
  }

  stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  pauseTimer() {
    _timer?.cancel();
  }
}

class VideoPreview extends StatefulWidget {
  final VideoPlayerController controller;
  const VideoPreview({super.key, required this.controller});

  @override
  State<VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<VideoPreview> {
  // Slider
  double max = 0.0;
  double current = 0.0;
  Duration maxDuration = const Duration();
  Duration remaining = const Duration();
  Duration elapsed = const Duration();

  @override
  void initState() {
    init();
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: widget.controller.value.aspectRatio,
            child: VideoPlayer(widget.controller),
          ),
        ),
        Positioned(
          bottom: 15,
          left: 8,
          right: 8,
          child: SizedBox(
              child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Each label gets at most half the row and shrinks to fit
                  // when large text would push the two past each other.
                  //Elapsed
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        formatDurationtoHHMMSS(elapsed),
                        textScaler: getAdaptiveTextScaler(context),
                        style: CustomTypography()
                            .bodyMedium(color: CustomColors.textWhite),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  //Remaining
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        formatDurationtoHHMMSS(remaining),
                        textScaler: getAdaptiveTextScaler(context),
                        style: CustomTypography()
                            .bodyMedium(color: CustomColors.textWhite),
                      ),
                    ),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderThemeData(
                    trackHeight: 8,
                    activeTrackColor: CustomColors.fillWhite,
                    thumbColor: CustomColors.fillWhite,
                    inactiveTrackColor: Color(0xFF545454),
                    thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 2, elevation: 0),
                    overlayShape: SliderComponentShape.noThumb),
                child: Slider(
                  value: current,
                  max: max,
                  onChanged: (val) => seek(val),
                ),
              ),
            ],
          )),
        ),
      ],
    );
  }

  init() async {
    widget.controller.addListener(() {
      if (mounted) {
        setState(() {
          current = widget.controller.value.position.inMilliseconds.toDouble();
          elapsed = widget.controller.value.position;
          remaining = maxDuration - elapsed;
        });
      }
    });
    widget.controller.initialize().then((_) {
      if (mounted) {
        setState(() {
          max = widget.controller.value.duration.inMilliseconds.toDouble();
          maxDuration = widget.controller.value.duration;
          remaining = maxDuration;
        });
      }
    });
  }

  seek(double value) async {
    await widget.controller.seekTo(Duration(milliseconds: value.toInt()));
  }
}

class ViewAllMediaModal extends StatefulWidget {
  final List<Recording> recordings;
  final bool interactions;
  final Function(String path) delete;
  const ViewAllMediaModal(
      {super.key,
      required this.recordings,
      this.interactions = true,
      required this.delete});

  @override
  State<ViewAllMediaModal> createState() => _ViewAllMediaModalState();
}

class _ViewAllMediaModalState extends State<ViewAllMediaModal> {
  List<Recording> recordings = [];

  @override
  void initState() {
    recordings = widget.recordings;
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: Color(0xFFF3F3F3),
        borderRadius: BorderRadius.only(
            topLeft: Radius.circular(14), topRight: Radius.circular(14)),
      ),
      child: Column(
        children: [
          const SizedBox(
            height: 26,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: const Icon(
                    applyTextScaling: true,
                    CupertinoIcons.clear_circled_solid,
                    size: 26,
                    color: CustomColors.textSecondaryContent,
                  ),
                )
              ],
            ),
          ),
          Padding(
              padding: const EdgeInsets.fromLTRB(32, 32, 32, 8),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (int i = 0; i < widget.recordings.length; i++)
                    widget.recordings[i].type == 'video'
                        ? videoPreviewTile(widget.recordings[i].path)
                        : previewTile(widget.recordings[i].path)
                ],
              ))
        ],
      ),
    );
  }

  Widget previewTile(
    String path,
  ) {
    return FutureBuilder(
        future: getImageFile(path: path),
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return GestureDetector(
              onTap: () => showModal(snapshot.data!.path, 'image'),
              child: SizedBox(
                height: 140,
                width: 140,
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.file(
                        snapshot.data!,
                        fit: BoxFit.cover,
                        height: 140,
                        width: 140,
                      ),
                    ),
                    widget.interactions
                        ? Positioned(
                            top: 0,
                            right: 0,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: GestureDetector(
                                onTap: () => deleteRecording(path),
                                child: Container(
                                  decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFF616161)),
                                  child: Icon(
                                    applyTextScaling: true,
                                    Icons.remove,
                                    size: 28,
                                    color: CustomColors.fillWhite,
                                  ),
                                ),
                              ),
                            ))
                        : const SizedBox.shrink(),
                  ],
                ),
              ),
            );
          }

          return Container(
            height: 140,
            width: 140,
            decoration: BoxDecoration(
              color: CustomColors.greyDark,
              borderRadius: BorderRadius.circular(4),
            ),
          );
        });
  }

  Widget videoPreviewTile(String path) {
    return FutureBuilder(
        future: getVideoFileInfo(path: path),
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return GestureDetector(
              onTap: () => showModal(snapshot.data!.absolutePath, 'video'),
              child: SizedBox(
                height: 140,
                width: 140,
                child: Stack(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Image.file(
                        snapshot.data!.thumbnail,
                        fit: BoxFit.cover,
                        height: 140,
                        width: 140,
                      ),
                    ),
                    widget.interactions
                        ? Positioned(
                            top: 0,
                            right: 0,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: GestureDetector(
                                onTap: () => deleteRecording(path),
                                child: Container(
                                  decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Color(0xFF616161)),
                                  child: Icon(
                                    applyTextScaling: true,
                                    Icons.remove,
                                    size: 28,
                                    color: CustomColors.fillWhite,
                                  ),
                                ),
                              ),
                            ))
                        : const SizedBox.shrink(),
                    Positioned(
                        bottom: 0,
                        right: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Text(
                            formatDurationtoHHMMSS(snapshot.data!.length),
                            style: CustomTypography().custom(
                                color: CustomColors.textWhite,
                                fontWeight: FontWeight.w500),
                          ),
                        ))
                  ],
                ),
              ),
            );
          }

          return Container(
            height: 140,
            width: 140,
            decoration: BoxDecoration(
              color: CustomColors.greyDark,
              borderRadius: BorderRadius.circular(4),
            ),
          );
        });
  }

  void deleteRecording(String path) {
    widget.delete(path);
    setState(() {
      recordings.removeWhere((element) => element.path == path);
    });
  }

  void showModal(String path, String type) {
    final File _file = File(path);
    final width = MediaQuery.of(context).size.width;
    showModalBottomSheet(
        backgroundColor: CustomColors.fillNormal,
        barrierColor: CustomColors.fillNormal,
        context: context,
        isScrollControlled: true,
        isDismissible: false,
        enableDrag: false,
        elevation: 0,
        useSafeArea: true,
        builder: (context) => DraggableScrollableSheet(
              initialChildSize: 1,
              minChildSize: 1,
              snap: true,
              builder: (context, scrollController) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 24.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(left: 16.0),
                            child: GestureDetector(
                              onTap: () => Navigator.pop(context),
                              child: const Icon(
                                applyTextScaling: true,
                                CupertinoIcons.clear,
                                size: 24,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(
                      height: 32,
                    ),
                    type == 'video'
                        ? Expanded(
                            child:
                                LayoutBuilder(builder: (context, constraints) {
                              return VideoViewer(
                                file: _file,
                                height: constraints.maxHeight,
                                width: constraints.maxWidth,
                              );
                            }),
                          )
                        : Expanded(
                            child: Container(
                              width: width,
                              decoration: const BoxDecoration(
                                color: CustomColors.greyLight,
                              ),
                              child: Image.file(_file),
                            ),
                          ),
                  ],
                );
              },
            ));
  }
}

class BottomTimerModal extends StatefulWidget {
  final ValueListenable<Duration> remainingListenable;
  final bool isRunning;
  final bool isPaused;
  final bool showTimeUpOverlay;
  final bool playbackControls;
  final VoidCallback onClose;
  final VoidCallback onRestart;
  final VoidCallback onPauseResume;
  final VoidCallback onStop;

  const BottomTimerModal({
    super.key,
    required this.remainingListenable,
    required this.isRunning,
    required this.isPaused,
    required this.showTimeUpOverlay,
    required this.playbackControls,
    required this.onClose,
    required this.onRestart,
    required this.onPauseResume,
    required this.onStop,
  });

  @override
  State<BottomTimerModal> createState() => _BottomTimerModalState();
}

class _BottomTimerModalState extends State<BottomTimerModal>
    with TickerProviderStateMixin {
  double animationHeight = 0;
  // Icon Shake animation
  late AnimationController _shakeController;
  r.File? _riveFile;
  r.RiveWidgetController? _riveController;

  @override
  void initState() {
    super.initState();
    _loadRive();

    // Initialize animation controller
    _shakeController = AnimationController(
      duration: const Duration(milliseconds: 500),
      vsync: this,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _shakeController.repeat();
        }
      });
  }

  Future<void> _loadRive() async {
    final file = await r.File.asset(
      'assets/animations/onboarding/floats_in.riv',
      riveFactory: r.Factory.rive,
    );

    if (!mounted) {
      file?.dispose();
      return;
    }

    if (file != null) {
      final controller = r.RiveWidgetController(
        file,
        stateMachineSelector: r.StateMachineSelector.byName('Animation_12'),
      );
      setState(() {
        _riveFile = file;
        _riveController = controller;
        animationHeight = controller.artboard.height;
      });
    }
  }

  @override
  void dispose() {
    _riveController?.dispose();
    _riveFile?.dispose();
    _shakeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _mainArea();
  }

  Widget _mainArea() {
    final media = MediaQuery.of(context);
    final width = media.size.width;

    return Container(
      width: width,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xff4186F5), Color(0xff626AD9)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        image: const DecorationImage(
          image: AssetImage('assets/images/Meditation_timer_background.png'),
          fit: BoxFit.fitWidth,
          alignment: Alignment.topCenter,
        ),
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(20),
          topRight: Radius.circular(20),
        ),
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          _buildTimerDisplay(media),
          const SizedBox(height: 81),
          _buildRiveAnimation(media),
          _buildTimerControls(),
        ],
      ),
    );
  }

  Widget _buildTimerDisplay(MediaQueryData media) {
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final textScale = media.textScaler.scale(1);

    // Positioning: proportional + text scaling
    final double topPos = (screenHeight * 0.12) * (textScale > 1 ? 0.8 : 1);
    final double sidePadding = screenWidth * 0.07;

    // Icon size: scales but capped
    const double iconSize = 32;

    return Positioned(
      top: topPos,
      left: sidePadding,
      right: sidePadding,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          widget.showTimeUpOverlay
              ? const SizedBox.shrink()
              : Image.asset(
                  'assets/images/icons/pace.png',
                  height: getAdaptiveTextScaler(context).scale(iconSize),
                  width: getAdaptiveTextScaler(context).scale(iconSize),
                ),
          const SizedBox(width: 8), // spacing proportional to width
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown, // prevents clipping if space is tight
              child: widget.showTimeUpOverlay
                  ? Text(
                      "Time's Up!",
                      textAlign: TextAlign.center,
                      style: CustomTypography().custom(
                        color: CustomColors.textWhite,
                        fontWeight: FontWeight.w400,
                        fontSize: 48,
                      ),
                    )
                  : ValueListenableBuilder<Duration>(
                      valueListenable: widget.remainingListenable,
                      builder: (context, remaining, _) => Text(
                        formatMinsAndSecs(remaining),
                        textAlign: TextAlign.center,
                        style: CustomTypography()
                            .custom(
                          color: CustomColors.textWhite,
                          fontWeight: FontWeight.w400,
                          fontSize: 48,
                        )
                            .copyWith(
                          fontFeatures: const [
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRiveAnimation(MediaQueryData media) {
    return Positioned(
      top: 257,
      bottom: 154.37,
      right: 50,
      child: IgnorePointer(
        child: SizedBox(
          height: media.size.height,
          width: media.size.width,
          child: Transform(
            transform: Matrix4.translationValues(5, -animationHeight / 5, 0)
              ..multiply(Matrix4.diagonal3Values(-1.7, 1.7, 1.0)),
            alignment: Alignment.center,
            child: _riveController != null
                ? r.RiveWidget(
                    controller: _riveController!,
                    fit: r.Fit.contain,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }

  Widget _buildTimerControls() {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 100),
        child: widget.playbackControls || widget.showTimeUpOverlay
            ? Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _circleButton(
                    icon: Icons.close,
                    onTap: widget.onClose,
                    borderColor: CustomColors.fillWhite,
                  ),
                  const SizedBox(width: 37),
                  _mainControlButton(),
                  const SizedBox(width: 37),
                  widget.playbackControls
                      ? _circleButton(
                          icon: Icons.refresh_rounded,
                          onTap: widget.onRestart,
                          borderColor: CustomColors.productLightBackground,
                        )
                      : const SizedBox(width: 64, height: 64),
                ],
              )
            : _circleButton(
                icon: Icons.close,
                onTap: widget.onClose,
                borderColor: CustomColors.fillWhite,
              ),
      ),
    );
  }

  Widget _circleButton({
    required IconData icon,
    required VoidCallback onTap,
    required Color borderColor,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(maxHeight: 70, maxWidth: 70),
        width: getAdaptiveTextScaler(context).scale(64),
        height: getAdaptiveTextScaler(context).scale(64),
        decoration: BoxDecoration(
          border: Border.all(width: 2, color: borderColor),
          borderRadius: BorderRadius.circular(100),
        ),
        child: Icon(icon,
            size: getAdaptiveTextScaler(context).scale(24),
            color: CustomColors.fillWhite),
      ),
    );
  }

  Widget _mainControlButton() {
    return GestureDetector(
      onTap: widget.showTimeUpOverlay ? widget.onStop : widget.onPauseResume,
      child: Container(
        constraints: const BoxConstraints(maxHeight: 100, maxWidth: 100),
        width: getAdaptiveTextScaler(context).scale(80),
        height: getAdaptiveTextScaler(context).scale(80),
        decoration: BoxDecoration(
          color: CustomColors.fillWhite,
          shape: BoxShape.circle,
        ),
        child: Center(
          child: widget.showTimeUpOverlay
              ? Icon(
                  CupertinoIcons.checkmark_alt,
                  size: getAdaptiveTextScaler(context).scale(40),
                  color: CustomColors.productNormal,
                )
              : (widget.isRunning && !widget.isPaused)
                  ? Icon(
                      CupertinoIcons.pause_fill,
                      size: getAdaptiveTextScaler(context).scale(40),
                      color: CustomColors.warningActive,
                    )
                  : Icon(
                      CupertinoIcons.play_fill,
                      size: getAdaptiveTextScaler(context).scale(40),
                      color: CustomColors.productNormal,
                    ),
        ),
      ),
    );
  }
}
