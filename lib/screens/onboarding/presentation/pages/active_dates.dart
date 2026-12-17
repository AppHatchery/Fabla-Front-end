import 'dart:async' show unawaited;

import 'package:audio_diaries_flutter/core/usecases/page_timer.dart';
import 'package:audio_diaries_flutter/core/utils/quickstart_handler.dart';
import 'package:audio_diaries_flutter/services/pendo_service.dart';
import 'package:audio_diaries_flutter/services/route_service.dart';
import 'package:audio_diaries_flutter/theme/components/buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'dart:io' show Platform;

import '../../../../core/usecases/font_scaler_detector_and_adjuster.dart';
import '../../../../services/preference_service.dart';
import '../../../../theme/custom_colors.dart';
import '../../../../theme/custom_typography.dart';
import '../../domain/entities/participant.dart';
import '../cubit/setup/setup_cubit.dart';
import '../widgets/avatar_background.dart';
import '../widgets/fabio_speech_bubble.dart';
import '../widgets/study_calendar_picture.dart';

class ActiveDatesPage extends StatefulWidget {
  const ActiveDatesPage({super.key});

  @override
  State<ActiveDatesPage> createState() => _ActiveDatesPageState();
}

class _ActiveDatesPageState extends State<ActiveDatesPage>
    with WidgetsBindingObserver {
  late SetupCubit setupCubit;

  final PageTimer timer = PageTimer();
  TextScaler? scaler; // Get the size of the text scaler

  late bool isIos;
  late double bottomPadding;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    timer.start();
    setupCubit = BlocProvider.of<SetupCubit>(context);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      scaler = await fontScaler(context);
    });
    load();
    super.initState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      timer.start();
    } else if (state == AppLifecycleState.paused) {
      int spent = timer.stop();
      track(spent, "Paused");
    }
    super.didChangeAppLifecycleState(state);
  }

  @override
  void dispose() {
    timer.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height;
    final width = MediaQuery.of(context).size.width;
    isIos = Platform.isIOS;
    bottomPadding = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: CustomColors.fillWhite,
      appBar: AppBar(
        backgroundColor: CustomColors.backgroundSecondary,
        scrolledUnderElevation: 0.0,
        leading: IconButton(
            onPressed: () => {
                  track(timer.stop(), "Back"),
                  RouteService()
                      .navigateBack(context: context, current: 'active_dates')
                },
            icon: FittedBox(
              fit: BoxFit.contain,
              child: Icon(
                Icons.arrow_back_rounded,
                color: CustomColors.fillWhite,
                size: getAdaptiveTextScaler(context).scale(32),
              ),
            )),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: Container(
          color: CustomColors.backgroundSecondary,
          child: BlocConsumer<SetupCubit, SetupState>(
              builder: (context, state) {
                if (state is SetupInitial) {
                  return initial();
                } else if (state is SetupLoading) {
                  return loading();
                } else if (state is SetupLoaded) {
                  final participant = state.participant;
                  if (participant != null) {
                    return loaded(height, width, participant);
                  } else {
                    return initial();
                  }
                }
                return initial();
              },
              listener: (context, state) {}),
        ),
      ),
    );
  }

  Widget initial() {
    return Container();
  }

  Widget loading() {
    return const Center(child: CircularProgressIndicator());
  }

  Widget loaded(double height, double width, Participant participant) {
    return LayoutBuilder(
      builder: (context, constraints) => Container(
        color: CustomColors.fillWhite,
        constraints: BoxConstraints(minHeight: constraints.maxHeight),
        child: Column(
          children: [
            Expanded(
              child: LayoutBuilder(builder: (context, constraint) {
                return Container(
                  color: CustomColors.backgroundSecondary,
                  height: constraint.maxHeight,
                  width: width,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SizedBox(
                        height: constraint.maxHeight,
                        width: width,
                        child: AvatarBackground(
                            height: constraint.maxHeight,
                            width: width,
                            image: "",
                            avatarType: "animation",
                            animation:
                                "assets/animations/onboarding/active_dates.riv",
                            scrollable: false,
                            stateMachineName: 'Animation_12',
                            foregroundHeight: fabioSpaceRatio,
                            avatarShiftX: -0.24,
                            avatarOverlay: fabioSays(width,
                                "All set ${participant.name}, here is your study schedule!"),
                            onContinue: () => navigateToNextPage(context),
                            children: [
                              Text(
                                "Study at a Glance",
                                style: CustomTypography().titleLarge(),
                              ),
                              const SizedBox(
                                height: 12,
                              ),
                              const StudyCalendarPicture(),
                              const SizedBox(
                                height: 24,
                              ),
                              const Padding(
                                padding: EdgeInsets.only(left: 8),
                                child: StudyCalendarLegend(),
                              ),
                            ]),
                      ),
                    ],
                  ),
                );
              }),
            ),
            Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: bottomPadding > 0
                    ? bottomPadding + 16
                    : (isIos ? 34 + 16 : 16),
              ),
              child: CustomFlatButton(
                  onClick: () => navigateToNextPage(context), text: "Continue"),
            )
          ],
        ),
      ),
    );
  }

  /// How far down the animation the white sheet starts. Leaves room above it
  /// for Fabio and his speech bubble.
  static const double fabioSpaceRatio = 0.72;

  /// Fabio's speech bubble, to the right of where he peeks in.
  Widget fabioSays(double width, String text) {
    return Padding(
      padding: EdgeInsets.only(left: width * 0.36, right: 16, bottom: 8),
      child: LayoutBuilder(
        builder: (context, constraints) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.bottomLeft,
          child: SizedBox(
            width: constraints.maxWidth,
            child: FabioSpeechBubble(text: text),
          ),
        ),
      ),
    );
  }

  void navigateToNextPage(BuildContext context) async {
    await PreferenceService()
        .setBoolPreference(key: 'active_dates_seen', value: true);

    if (context.mounted) {
      track(timer.stop(), "Finished");
      RouteService().navigate(null, context: context, current: 'active_dates');
    }
  }

  track(int spent, String status) async {
    await PendoService.track("Active Dates",
        {"time_on_page": spent, "status": status, "Font Scaler": "$scaler"});
  }

  void load() {
    setupCubit.load();
    // Kick off the quickstart video fetch here, two screens before the user
    // reaches the homepage, so the URLs are cached by the time the
    // quickstart modal or Settings > Quickstart need them.
    unawaited(QuickstartHandler().ensureVideosCached());
  }
}
