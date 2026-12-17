import 'package:audio_diaries_flutter/core/usecases/diary.dart';
import 'package:audio_diaries_flutter/core/usecases/font_scaler_detector_and_adjuster.dart';
import 'package:audio_diaries_flutter/core/usecases/notifications.dart';
import 'package:audio_diaries_flutter/core/usecases/page_timer.dart';
import 'package:audio_diaries_flutter/core/utils/formatter.dart';
import 'package:audio_diaries_flutter/core/utils/statuses.dart';
import 'package:audio_diaries_flutter/screens/diary/presentation/cubit/session/diary_session_cubit.dart';
import 'package:audio_diaries_flutter/screens/diary/presentation/widgets/audio_quiestions_widget.dart';
import 'package:audio_diaries_flutter/screens/diary/presentation/widgets/question_widgets.dart';
import 'package:audio_diaries_flutter/services/diary_progress_live_activity_service.dart';
import 'package:audio_diaries_flutter/services/diary_progress_notification_service.dart';
import 'package:audio_diaries_flutter/services/pendo_service.dart';
import 'package:audio_diaries_flutter/services/preference_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/utils/types.dart';
import '../../../../main.dart';
import '../../../../theme/components/buttons.dart';
import '../../../../theme/components/indicators.dart';
import '../../../../theme/custom_colors.dart';
import '../../../../theme/custom_icons.dart';
import '../../../../theme/custom_typography.dart';
import '../../../../theme/dialogs/bottom_modals.dart';
import '../../data/diary.dart';
import '../../data/prompt.dart';
import '../../domain/repository/diary_repository.dart';
import 'diarysummary.dart';
import '../../../../core/utils/recording_answer_gate.dart';

class NewDiaryPage extends StatefulWidget {
  final DiaryModel diary;
  final int? index;

  const NewDiaryPage({super.key, required this.diary, this.index});

  @override
  State<NewDiaryPage> createState() => _NewDiaryPageState();
}

class _NewDiaryPageState extends State<NewDiaryPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> key = GlobalKey<ScaffoldState>();
  late PageController controller;
  late DiarySessionCubit sessionCubit;
  int currentPage = 0;

  // Tracks the visible list length across builds so we can detect changes
  int _lastVisibleCount = 0;

  final PageTimer timer = PageTimer();
  bool ableToContinue = false;
  bool showCloseIcon = true;
  // Functions to run before moving to the next page
  List<Function> preFunctions = [];
  // One key per prompt id, so the open question can be scrolled to the top.
  final Map<int, GlobalKey<_QuestionPageState>> _questionPageKeys = {};
  // The prompts conditional logic currently shows; currentPage indexes this.
  List<PromptModel> _visiblePrompts = [];
  // Whether the diary has been opened on its resume page yet.
  bool _resumed = false;
  // The diary's progress away from the app: an Android notification, and
  // an iOS Live Activity. Each is a no-op on the other platform.
  late final DiaryProgressNotificationService _progressNotification =
      DiaryProgressNotificationService(
          onAnswerNext: _answerNextFromNotification);
  late final DiaryProgressLiveActivityService _liveActivity =
      DiaryProgressLiveActivityService(
          questionCount: widget.diary.prompts.length,
          closesAt: widget.diary.due.isAfter(DateTime.now())
              ? widget.diary.due
              : null);

  bool get _appInForeground =>
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  PromptModel? get _currentPrompt => currentPage < _visiblePrompts.length
      ? _visiblePrompts[currentPage]
      : null;

  /// The open question's place in the whole diary, matching the progress bar
  /// and the "Question X/Y" label.
  int get _questionNumber {
    final prompt = _currentPrompt;
    if (prompt == null) return currentPage + 1;
    return widget.diary.prompts.indexWhere((p) => p.id == prompt.id) + 1;
  }

  bool get _isCurrentPageLast => currentPage >= _visiblePrompts.length - 1;

  /// Where to open the diary: the question in [NewDiaryPage.index] (the last
  /// answered one, as a place in the whole diary), or the last question of a
  /// completed diary. Mapped onto the visible prompts; when skip logic hides
  /// that question, the nearest visible one before it.
  int? _resumePage(List<PromptModel> visible) {
    final prompts = widget.diary.prompts;
    if (visible.isEmpty || prompts.isEmpty) return null;
    final int target;
    if (widget.index != null) {
      target = widget.index!.clamp(0, prompts.length - 1);
    } else if (widget.diary.status == DiaryStatus.complete) {
      target = prompts.length - 1;
    } else {
      return null;
    }
    final visibleIds = {for (final p in visible) p.id};
    for (var i = target; i >= 0; i--) {
      if (visibleIds.contains(prompts[i].id)) {
        return visible.indexWhere((p) => p.id == prompts[i].id);
      }
    }
    return 0;
  }

  /// Opens the diary on its resume page once, after the PageView exists.
  void _resumeOnce(List<PromptModel> visible) {
    if (_resumed) return;
    _resumed = true;
    final page = _resumePage(visible);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (page != null && page != currentPage && controller.hasClients) {
        controller.jumpToPage(page);
      }
      _syncLiveActivity();
    });
  }

  /// Whether the open question counts as answered, for "Next question
  /// waiting". ableToContinue also unlocks optional questions and
  /// instructions straight away, so only a required, answered one counts.
  bool get _currentAnswered {
    final prompt = _currentPrompt;
    return prompt != null &&
        ableToContinue &&
        prompt.required &&
        prompt.responseType != ResponseType.instruction;
  }

  /// Puts the open question on the Lock Screen and Dynamic Island, or the
  /// next one once this one is answered ("Next question waiting").
  void _syncLiveActivity() {
    if (!_unfinished || _currentPrompt == null) return;
    _liveActivity.show(_questionNumber,
        waiting: _currentAnswered && !_isCurrentPageLast);
  }

  //get page => currentPage = widget.diary.prompts.length;

  @override
  void initState() {
    super.initState();
    controller = PageController();
    controller.addListener(() {
      final page = controller.page?.round();
      if (page != null && page != currentPage && mounted) {
        setState(() => currentPage = page);
        _syncLiveActivity();
      }
    });
    sessionCubit = BlocProvider.of<DiarySessionCubit>(context);
    sessionCubit.init(widget.diary);
    timer.start();
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    showTip();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      trackExit("Paused");
      track(timer.stop(), "Paused");
      _showProgressNotification();
    } else if (state == AppLifecycleState.resumed) {
      timer.start();
      _progressNotification.hide();
    }
  }

  /// Leaves a notification for a diary the participant walked away from:
  /// "Next question waiting" once the current question is answered, else
  /// "Diary in progress". Not while a recording or timer sheet is on top:
  /// those post their own notification. Nor for a finished diary, or one with
  /// the summary page showing.
  void _showProgressNotification() {
    if (!mounted) return;
    final onScreen = ModalRoute.of(context)?.isCurrent ?? false;
    if (!_unfinished || !onScreen || _currentPrompt == null) return;

    _progressNotification.show(
      questionNumber: _questionNumber,
      questionCount: widget.diary.prompts.length,
      currentAnswered: _currentAnswered,
      closesAt: widget.diary.due,
    );
    _scheduleClosingReminder();
  }

  bool get _unfinished =>
      widget.diary.status == DiaryStatus.idle ||
      widget.diary.status == DiaryStatus.ongoing;

  /// Arms "Diary closes soon" with where the participant is now. Called each
  /// time they leave the diary, so the reminder carries their latest place.
  void _scheduleClosingReminder() {
    if (!_unfinished) return;
    _progressNotification.scheduleClosingReminder(
      diaryId: widget.diary.id,
      closesAt: widget.diary.due,
      questionNumber: _questionNumber,
      questionCount: widget.diary.prompts.length,
      currentAnswered: _currentAnswered,
    );
  }

  /// An answer saved with the app away, e.g. Save on the recording
  /// notification. Deferred a turn so the closing sheet is off the stack and
  /// this page counts as on screen.
  void _onAnswerSavedInBackground() {
    if (_appInForeground) return;
    Future<void>.delayed(Duration.zero, _showProgressNotification);
  }

  /// Answer on "Next question waiting": the app is reopening on the answered
  /// question, so move on to the one the notification named.
  void _answerNextFromNotification() {
    if (!mounted || !ableToContinue || _isCurrentPageLast) return;
    nextPage();
  }

  @override
  void dispose() {
    _liveActivity.end();
    // Leaving an unfinished diary: the reminder keeps its place for later.
    _scheduleClosingReminder();
    _progressNotification.dispose();
    controller.dispose();
    timer.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Reads the visible prompts as they are now, not as they were when a
  /// button or sheet was built: an answer can reveal a follow-up question.
  void nextPage() {
    for (var fn in preFunctions) {
      fn();
    }
    if (currentPage < _visiblePrompts.length - 1) {
      track(timer.reset(), "Next");
      controller.nextPage(
          duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    } else {
      if (widget.diary.status == DiaryStatus.submitted ||
          widget.diary.status == DiaryStatus.missed) {
        Navigator.pop(context);
      } else {
        widget.diary.status = DiaryStatus.complete;
        _progressNotification.cancelClosingReminder(widget.diary.id);
        DiaryRepository().updateDiary(widget.diary);
        diaryEnd(diaryID: widget.diary.id.toString());
        _liveActivity.end();
        track(timer.stop(), "Finished");
        Navigator.push(
            context,
            MaterialPageRoute(
                builder: (context) => DiarySummaryPage(diary: widget.diary),
                settings: const RouteSettings(name: "/DiarySummaryPage")));
      }
    }
  }

  void previousPage() {
    for (var fn in preFunctions) {
      fn();
    }
    if (currentPage > 0) {
      controller.previousPage(
          duration: const Duration(milliseconds: 300), curve: Curves.easeInOut);
    } else {
      Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(
              builder: (context) => const Hub(),
              settings: const RouteSettings(name: "/Hub")),
          (route) => false);
    }
  }

  void _scrollToTopOfCurrentQuestion() {
    final prompt = _currentPrompt;
    if (prompt == null) return;
    _questionPageKeys[prompt.id]?.currentState?.scrollToTop();
  }

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        previousPage();
        return false;
      },
      child: BlocConsumer<DiarySessionCubit, DiarySessionState>(
        buildWhen: (_, current) =>
            current is DiarySessionReady ||
            current is DiarySessionLoading ||
            current is DiarySessionError,
        builder: (context, state) {
          if (state is DiarySessionLoading) return _buildLoading();
          if (state is DiarySessionReady) return _buildDiary(state);
          if (state is DiarySessionError) return _buildLoadFailed();
          return _buildLoading();
        },
        listener: (context, state) {
          if (state is DiarySessionReady) {
            // When the visible list changes size, keep the same prompt on screen
            if (state.visiblePrompts.length != _lastVisibleCount &&
                _lastVisibleCount > 0) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (controller.hasClients) {
                  controller.jumpToPage(
                      currentPage.clamp(0, state.visiblePrompts.length - 1));
                }
              });
            }
            _lastVisibleCount = state.visiblePrompts.length;
            _visiblePrompts = state.visiblePrompts;
            _syncLiveActivity();
          }
        },
      ),
    );
  }

  Widget _buildLoading() {
    return const Scaffold(
      body: Center(child: CircularProgressIndicator()),
    );
  }

  /// Shown when the diary's questions could not be loaded, instead of an
  /// endless spinner.
  Widget _buildLoadFailed() {
    return _buildMessage(
      "We couldn't open this diary. Please try again, or contact your study team if this keeps happening.",
      buttonText: "Back to Home",
      onClick: previousPage,
    );
  }

  /// Shown when conditional logic leaves no question to answer.
  Widget _buildNoQuestions() {
    return _buildMessage(
      "There are no questions for you to answer in this diary right now.",
      buttonText: "Review Summary",
      onClick: nextPage,
    );
  }

  Widget _buildMessage(String message,
      {required String buttonText, required VoidCallback onClick}) {
    return Scaffold(
      backgroundColor: CustomColors.fillNormal,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Expanded(
                child: Center(
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    textScaler: getAdaptiveTextScaler(context),
                    style: CustomTypography()
                        .bodyLarge(color: CustomColors.textNormalContent),
                  ),
                ),
              ),
              CustomFlatButton(onClick: onClick, text: buttonText),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiary(DiarySessionReady state) {
    final visiblePrompts = state.visiblePrompts;
    _visiblePrompts = visiblePrompts;
    if (visiblePrompts.isEmpty) return _buildNoQuestions();
    // A shorter list (an answer hid later questions) must not leave the
    // page index past its end before the post-frame jump runs.
    if (currentPage >= visiblePrompts.length) {
      currentPage = visiblePrompts.length - 1;
    }
    _resumeOnce(visiblePrompts);
    final isLastPage = currentPage == visiblePrompts.length - 1;

    return Scaffold(
      key: key,
      backgroundColor: CustomColors.fillNormal,
      appBar: AppBar(
        backgroundColor: CustomColors.fillNormal,
        scrolledUnderElevation: 0.0,
        automaticallyImplyLeading: false,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SizedBox(width: 7),
              IconButton(
                onPressed: () {
                  if (widget.diary.status == DiaryStatus.ongoing) {
                    scheduleContinueDiaryNotifications(widget.diary.id);
                  }
                  trackExit("Closed");
                  track(timer.stop(), "Close");
                  for (var fn in preFunctions) {
                    fn();
                  }
                  Navigator.pushAndRemoveUntil(
                    context,
                    PageRouteBuilder(
                      pageBuilder: (context, animation, secondaryAnimation) =>
                          const Hub(),
                      transitionsBuilder:
                          (context, animation, secondaryAnimation, child) {
                        const begin = Offset(-1.0, 0.0);
                        const end = Offset.zero;
                        const curve = Curves.easeInOut;
                        final tween = Tween(begin: begin, end: end)
                            .chain(CurveTween(curve: curve));
                        return SlideTransition(
                            position: animation.drive(tween), child: child);
                      },
                      transitionDuration: const Duration(milliseconds: 300),
                    ),
                    (route) => false,
                  );
                },
                icon: const Icon(CustomIcons.close),
                iconSize: getAdaptiveTextScaler(context).scale(15.0),
              ),
              Expanded(
                child: CustomBarIndicator(
                    pageCount: widget.diary.prompts.length,
                    currentPage: currentPage < visiblePrompts.length
                        ? widget.diary.prompts.indexWhere(
                            (p) => p.id == visiblePrompts[currentPage].id)
                        : 0),
              ),
              const SizedBox(width: 15),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: 8, right: 8, bottom: 12),
              child: PageView(
                key: const PageStorageKey('diaryPageView'),
                physics: const NeverScrollableScrollPhysics(),
                controller: controller,
                onPageChanged: (idx) {
                  setState(() {
                    currentPage = idx;
                    ableToContinue = false;
                  });
                  _syncLiveActivity();
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      _scrollToTopOfCurrentQuestion();
                    }
                  });
                },
                children: visiblePrompts.asMap().entries.map((entry) {
                  final scaffoldKey = GlobalKey<ScaffoldState>();
                  return QuestionPage(
                    key: _questionPageKeys.putIfAbsent(
                        entry.value.id, () => GlobalKey<_QuestionPageState>()),
                    index: entry.key,
                    currentPage: currentPage,
                    diary: widget.diary,
                    prompt: entry.value,
                    scaffoldKey: scaffoldKey,
                    answerAdded: (value) {
                      if (!mounted) return;
                      setState(() => ableToContinue = value);
                      _syncLiveActivity();
                      if (value) _onAnswerSavedInBackground();
                    },
                    previousPage: previousPage,
                    nextPage: nextPage,
                    isLastPage: isLastPage,
                    addToPreFunction: (fn) => preFunctions.add(fn),
                  );
                }).toList(),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 30),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Visibility(
                      visible: currentPage != 0,
                      child: CustomElevatedIconButton(
                        onClick: () {
                          track(timer.reset(), "Previous");
                          previousPage();
                        },
                        icon: Icons.arrow_back,
                        iconColor: CustomColors.productNormal,
                        color: CustomColors.fillWhite,
                        shadowColor: Colors.transparent,
                        border: Border.all(
                          color: CustomColors.productBorderNormal,
                          width: 2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: CustomFlatButton(
                        isDisabled:
                            _currentPrompt?.responseType == ResponseType.timer
                                ? false
                                : !ableToContinue,
                        onClick: nextPage,
                        text: "Next",
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void showTip() async {
    bool show =
        await PreferenceService().getBoolPreference(key: "show_diary_tip") ??
            true;
    if (show && mounted) {
      Future.delayed(const Duration(milliseconds: 500),
          () async => await PendoService.track("DiaryPopUp", null));
    }
  }

  track(int spent, String status) async {
    await PendoService.track("Diary Entry", {
      "time_on_page": spent,
      "status": status,
      "diary": widget.diary.name,
      "prompt": currentPage + 1,
    });
  }

  trackExit(String state) async {
    final now = DateTime.now();
    PendoService.track("Exit Survey", {
      "question_at_exit": "${currentPage + 1}",
      "diary_id": widget.diary.id,
      "diary_name": widget.diary.name,
      "time": now.toIso8601String(),
      "state": state,
    });
  }
}

class QuestionPage extends StatefulWidget {
  final DiaryModel diary;
  final PromptModel prompt;
  final GlobalKey<ScaffoldState> scaffoldKey;
  final ValueChanged<bool> answerAdded;
  final int currentPage;
  final int index;
  final VoidCallback nextPage;
  final VoidCallback previousPage;
  final ValueChanged<Function> addToPreFunction;
  final bool? isLastPage;

  const QuestionPage({
    super.key,
    required this.diary,
    required this.prompt,
    required this.scaffoldKey,
    required this.currentPage,
    required this.index,
    required this.answerAdded,
    required this.previousPage,
    required this.nextPage,
    required this.addToPreFunction,
    this.isLastPage,
  });

  @override
  State<QuestionPage> createState() => _QuestionPageState();
}

class _QuestionPageState extends State<QuestionPage>
    with WidgetsBindingObserver, RecordingAnswerGate<QuestionPage> {
  final ScrollController _scrollController = ScrollController();
  void scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  late PromptModel promptModel;
  late DiarySessionCubit sessionCubit;

  bool disabled = false;
  PersistentBottomSheetController? _bottomSheetController;
  bool isClicked = false;

  /// Uses [promptModel], the live prompt, not `widget.prompt`: the flow swaps
  /// prompts under one State, so the row has to leave whichever prompt is on
  /// screen now.
  @override
  void discardRecording(String path) => sessionCubit.removeAnswer(
        prompt: promptModel,
        path: path,
      );

  @override
  bool get gatedPromptIsSingleAnswer =>
      !(widget.prompt.option?.multipleAnswers ?? false);

  @override
  Future<void> reevaluateAnswers() => checkForResponse(promptModel);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    promptModel = widget.prompt;
    sessionCubit = BlocProvider.of<DiarySessionCubit>(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      checkForResponse(promptModel);
      if (promptModel.responseType == ResponseType.instruction) {
        save(promptModel, 'read', 'other', 0);
      }
    });
  }

  @override
  void didUpdateWidget(QuestionPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prompt != widget.prompt) {
      setState(() => promptModel = widget.prompt);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) checkForResponse(widget.prompt);
      });
    } else if (oldWidget.currentPage != widget.currentPage &&
        widget.currentPage == widget.index) {
      // This page just became active — re-evaluate the Next button
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) checkForResponse(promptModel);
      });
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused &&
        widget.diary.status == DiaryStatus.ongoing) {
      scheduleContinueDiaryNotifications(widget.diary.id);
    }
    super.didChangeAppLifecycleState(state);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: BlocListener<DiarySessionCubit, DiarySessionState>(
        listener: (context, state) {
          if (state is DiarySessionResponseSaved &&
              state.promptId == widget.prompt.id) {
            setState(() => promptModel = state.updatedPrompt);
            checkForResponse(state.updatedPrompt);
            // After the next frame, once the diary has rebuilt with any
            // question this answer revealed, so the sheet's label and its
            // Next go to that question rather than to the summary.
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _showSuccessModal();
            });
          } else if (state is DiarySessionSaveFailed &&
              state.promptId == widget.prompt.id) {
            // Nothing was stored: put the question back as it was saved and
            // tell the participant, so the answer is not silently lost.
            setState(() {});
            checkForResponse(promptModel);
            _showErrorModal();
          } else if (state is DiarySessionResponseDeleted &&
              state.promptId == widget.prompt.id) {
            _dismissSuccessModal();
            checkForResponse(promptModel);
          }
        },
        child: buildPrompt(promptModel),
      ),
    );
  }

  Widget buildPrompt(PromptModel prompt) {
    Widget responseWidget;

    if (prompt.responseType == ResponseType.slider) {
      responseWidget = SliderQuestionCard(
        value: prompt.answer?.response != null
            ? double.parse(prompt.answer!.response!.first)
            : prompt.option!.defaultValue!.toDouble(),
        scaleMin: prompt.option!.minValue!,
        scaleMax: prompt.option!.maxValue!,
        scaleMinText: prompt.option!.minLabel,
        scaleMaxText: prompt.option!.maxLabel,
        onSliderValueChanged: (value) {
          save(prompt, value.toString(), 'other', 0);
          widget.answerAdded(true);
        },
        isSliderEnabled: !disabled,
      );
    } else if (prompt.responseType == ResponseType.multiple) {
      final selected = prompt.answer?.response != null
          ? prompt.answer?.response!.first.split("/ ")
          : <String>[];
      responseWidget = MultipleQuestion(
        options: prompt.option!.choices!,
        selected: selected,
        onChanged: (value) {
          final response = value.join("/ ");
          save(prompt, response.isEmpty ? null : response, 'other', 0);
          widget.answerAdded(response.isNotEmpty);
        },
        disabled: disabled,
      );
    } else if (prompt.responseType == ResponseType.radio) {
      responseWidget = RadioQuestion(
        value: prompt.answer?.response?.first,
        options: prompt.option!.choices!,
        onChanged: (value) {
          save(prompt, value, 'other', 0);
          widget.answerAdded(value != null);
        },
        disabled: disabled,
      );
    } else if (prompt.responseType == ResponseType.text) {
      responseWidget = FreeTextQuestionCard(
        diary: widget.diary,
        respond: (String type, int? index) =>
            recordResponse(prompt, type, index: index),
        prompt: prompt,
      );
    } else if (prompt.responseType == ResponseType.audio ||
        prompt.responseType == ResponseType.textAudio) {
      responseWidget = AudioTextCard(
        diary: widget.diary,
        respond: (String type, int? index) =>
            recordResponse(prompt, type, index: index),
        prompt: prompt,
        answers: answers,
        onPlaybackResolved: onPlaybackResolved,
        onDismissRecording: onDismissRecording,
        recordingsUnchecked: answersCouldNotBeChecked,
      );
    } else if (prompt.responseType == ResponseType.webview) {
      responseWidget = WebViewResponseCard(
          prompt: prompt,
          diary: widget.diary,
          respond: (answer) => save(prompt, answer, 'other', 0));
    } else if (prompt.responseType == ResponseType.timer) {
      final completedTimes = prompt.answer?.response != null
          ? prompt.answer?.response!.first.split("| ")
          : <String>[];
      responseWidget = TimerWidget(
        time: prompt.option?.timerLength ?? const Duration(seconds: 30),
        userInteraction: prompt.option?.userInteraction ?? false,
        playbackControls: prompt.option?.playbackControl ?? false,
        // This page's own place, not the pager's current page: the pager
        // builds the next page while the previous one is still showing.
        questionNumber:
            widget.diary.prompts.indexWhere((p) => p.id == prompt.id) + 1,
        questionCount: widget.diary.prompts.length,
        respond: (answer) {
          final completed = completedTimes ?? [];
          completed.add(answer);
          save(prompt, completed.join("| "), 'other', 0);
        },
        addToPreFunction: (fn) => widget.addToPreFunction(fn),
      );
    } else if (prompt.responseType == ResponseType.image) {
      responseWidget = VisualResponseWidget(
          diary: widget.diary,
          prompt: prompt,
          respond: (answer, [type]) => save(prompt, answer, 'image', null));
    } else if (prompt.responseType == ResponseType.video) {
      responseWidget = VisualResponseWidget(
          diary: widget.diary,
          prompt: prompt,
          respond: (answer, [type]) => save(prompt, answer, 'video', null));
    } else if (prompt.responseType == ResponseType.imageVideo) {
      responseWidget = VisualResponseWidget(
          diary: widget.diary,
          prompt: prompt,
          respond: (answer, [type]) =>
              save(prompt, answer, type ?? 'video', null));
    } else if (prompt.responseType == ResponseType.timePicker) {
      responseWidget = TimePickerWidget(
          prompt: prompt,
          respond: (answer) => save(prompt, answer, "other", 0));
    } else {
      responseWidget = const SizedBox.shrink();
    }

    String questionTip = "";
    if (prompt.responseType == ResponseType.slider) {
      questionTip = prompt.subtitle ?? "Please use the slider to rate:";
    } else if (prompt.responseType == ResponseType.multiple) {
      questionTip = prompt.subtitle ?? "Please check all that apply:";
    } else if (prompt.responseType == ResponseType.radio) {
      questionTip = prompt.subtitle ?? "Please check 1 option:";
    } else if (prompt.responseType == ResponseType.text) {
      questionTip = prompt.subtitle ?? "Please type your answer:";
    } else if (prompt.responseType == ResponseType.webview) {
      questionTip =
          prompt.subtitle ?? "Tap ‘Finish’ when you’ve completed the survey";
    } else if (prompt.responseType == ResponseType.timer) {
      questionTip =
          'Hit the "Start" button to begin meditation countdown.\nDuring the countdown, if you leave the page, the timer will continue on the background.';
    } else if (prompt.responseType == ResponseType.timePicker) {
      questionTip = prompt.subtitle ?? "";
    }

    return (prompt.responseType == ResponseType.audio ||
            prompt.responseType == ResponseType.textAudio)
        ? AudioQuestionsWidget(
            diary: widget.diary,
            prompt: prompt,
            currentPage: widget.currentPage,
            responseWidget: responseWidget,
            bottomSheetController: _bottomSheetController,
            scrollController: _scrollController,
          )
        : prompt.responseType == ResponseType.instruction
            ? SingleChildScrollView(
                child: SizedBox(
                  child: CustomFormatterText(text: prompt.question),
                ),
              )
            : Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                width: MediaQuery.of(context).size.width,
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.all(Radius.circular(10)),
                  color: CustomColors.fillWhite,
                ),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                              alignment: Alignment.topLeft,
                              child: WordSafeText(
                                "Question ${widget.diary.prompts.indexWhere((p) => p.id == widget.prompt.id) + 1}/${widget.diary.prompts.length}",
                                style: CustomTypography().button(),
                              )),
                          const SizedBox(height: 15),
                        ],
                      ),

                      const SizedBox(
                        height: 12,
                      ),

                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              textScaler: getAdaptiveTextScaler(context),
                              prompt.question.toString(),
                              style: CustomTypography().titleLarge(),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                                textScaler: getAdaptiveTextScaler(context),
                                questionTip,
                                style: CustomTypography().bodyLarge(
                                    color: CustomColors.textNormalContent,
                                    weight: FontWeight.w400)),
                          )
                        ],
                      ),
                      SizedBox(
                          height: (prompt.responseType == ResponseType.text ||
                                  prompt.responseType == ResponseType.radio ||
                                  prompt.responseType == ResponseType.multiple)
                              ? 48
                              : 112),
                      responseWidget,
                      if (widget.diary.status != DiaryStatus.submitted &&
                          widget.diary.status != DiaryStatus.missed &&
                          prompt.responseType == ResponseType.audio)
                        SizedBox(
                            height: MediaQuery.of(context).size.height * 0.3),

                      // const CustomTextButton(
                      //     onClick: null, text: "I DON'T WANT TO ANSWER THIS QUESTION"),
                    ],
                  ),
                ),
              );
  }

  ///Checks whether the provided prompt has a response
  ///Returns a bool for [`able to continue`] that allows the user to either proceed or not
  ///depending on the availability of the response/recording
  Future<void> checkForResponse(PromptModel prompt) async {
    final answer = prompt.answer;

    final count = await countUsableAnswers(prompt);
    if (count == null) return;

    final usable = count.usable;

    if (!prompt.required) {
      widget.answerAdded(true);
      return;
    }

    bool isValidResponse = false;

    switch (prompt.responseType) {
      case ResponseType.instruction:
      case ResponseType.timer:
        isValidResponse = true;
        break;
      case ResponseType.textAudio:
        isValidResponse = usable > 0 || (answer?.response?.isNotEmpty ?? false);
        break;
      case ResponseType.audio:
      case ResponseType.image:
      case ResponseType.video:
      case ResponseType.imageVideo:
      case ResponseType.mediaImage:
      case ResponseType.mediaVideo:
        isValidResponse = usable > 0;
        break;
      default:
        isValidResponse = answer?.response?.isNotEmpty ?? false;
    }

    widget.answerAdded(isValidResponse);
  }

  void recordResponse(PromptModel prompt, String type, {int? index}) {
    if (type == "audio") {
      _track("Audio");
      showModalBottomSheet(
          backgroundColor: Colors.transparent,
          context: context,
          isScrollControlled: true,
          isDismissible: false,
          enableDrag: false,
          elevation: 0,
          useSafeArea: true,
          routeSettings: const RouteSettings(name: "/RecordingModal"),
          builder: (context) => DraggableScrollableSheet(
                initialChildSize: 1,
                minChildSize: 1,
                snap: true,
                builder: (context, scrollController) {
                  final hint = prompt.subtitle?.replaceAll(r'\\n', '\n');
                  return BottomRecordingModal(
                    promptId: prompt.id,
                    question: prompt.question,
                    subtitle: prompt.subtitle,
                    hint: hint,
                    limit: prompt.option?.maxLength,
                    questionNumber: widget.diary.prompts
                            .indexWhere((p) => p.id == prompt.id) +
                        1,
                    questionCount: widget.diary.prompts.length,
                    suggested: prompt.option?.suggestedLength,
                    onSave: (value) =>
                        save(prompt, value.toString(), "audio", null),
                  );
                },
              ));
    } else {
      _track("Text");
      showModalBottomSheet(
          backgroundColor: Colors.transparent,
          context: context,
          isScrollControlled: true,
          isDismissible: false,
          enableDrag: false,
          elevation: 0,
          useSafeArea: true,
          routeSettings: const RouteSettings(name: "/TextModal"),
          builder: (context) => DraggableScrollableSheet(
                initialChildSize: 1,
                minChildSize: 1,
                snap: true,
                builder: (context, scrollController) {
                  final hint = prompt.subtitle?.replaceAll(r'\\n', '\n');
                  return BottomTextModal(
                    prompt: prompt,
                    question: prompt.question,
                    hint: hint,
                    onSave: (value) =>
                        save(prompt, value.toString(), 'other', index),
                    index: index,
                    scrollController: scrollController,
                  );
                },
              ));
    }
  }

  void save(PromptModel prompt, dynamic response, String type, int? index) {
    if (widget.diary.status == DiaryStatus.idle) {
      widget.diary.status = DiaryStatus.ongoing;
      DiaryRepository().updateDiary(widget.diary);
    }
    sessionCubit.saveAnswer(
        prompt: prompt, response: response, type: type, index: index);
    cancelContinueNotifications(widget.diary.id);
    if (!isClicked && mounted) setState(() => isClicked = true);
  }

  void _showSuccessModal() {
    _bottomSheetController =
        widget.scaffoldKey.currentState?.showBottomSheet((context) {
      return BottomSuccessModal(
        previousPage: widget.previousPage,
        onNextQuestionClicked: widget.nextPage,
        text: (widget.isLastPage ?? true) ? "Review Summary" : "Next Question",
      );
    });
  }

  void _showErrorModal() {
    _bottomSheetController = widget.scaffoldKey.currentState
        ?.showBottomSheet((context) => const BottomErrorModal());
  }

  void _dismissSuccessModal() {
    _bottomSheetController?.close();
    _bottomSheetController = null;
  }

  _track(String option) async {
    await PendoService.track("Diary Entry Question Type", {
      "option_selected": option,
      "diary": widget.diary.name,
    });
  }
}
