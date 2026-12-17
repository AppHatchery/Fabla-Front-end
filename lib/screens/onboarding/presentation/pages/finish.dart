
import 'package:audio_diaries_flutter/core/usecases/page_timer.dart';
import 'package:audio_diaries_flutter/screens/onboarding/domain/repository/setup_repository.dart';
import 'package:audio_diaries_flutter/services/pendo_service.dart';
import 'package:audio_diaries_flutter/services/preference_service.dart';
import 'package:audio_diaries_flutter/services/route_service.dart';
import 'package:flutter/material.dart';
import 'package:rive/rive.dart' as rive;
import 'dart:io' show Platform;

import '../../../../core/usecases/font_scaler_detector_and_adjuster.dart';
import '../../../../theme/components/buttons.dart';
import '../../../../theme/custom_colors.dart';
import '../../../../theme/custom_typography.dart';
import '../../../../theme/resources/strings.dart';

class FinishPage extends StatefulWidget {
  const FinishPage({super.key});

  @override
  State<FinishPage> createState() => _FinishPageState();
}

class _FinishPageState extends State<FinishPage> with WidgetsBindingObserver {
  final PageTimer timer = PageTimer();
  TextScaler? scaler; // Get the size of the text scaler

  rive.File? _riveFile;
  rive.RiveWidgetController? _riveController;

  @override
  void initState() {
    WidgetsBinding.instance.addObserver(this);
    timer.start();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      scaler = await fontScaler(context);
    });
    _loadRive();
    super.initState();
  }

  Future<void> _loadRive() async {
    final file = await rive.File.asset(
      'assets/animations/onboarding/onboarding_congrats.riv',
      riveFactory: rive.Factory.rive,
    );
    if (file != null && mounted) {
      setState(() {
        _riveFile = file;
        _riveController = rive.RiveWidgetController(file);
      });
    }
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
    _riveController?.dispose();
    _riveFile?.dispose();
    timer.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height;
    final width = MediaQuery.of(context).size.width;
    final isIos = Platform.isIOS;
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: CustomColors.backgroundSecondary,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    Stack(
                      children: [
                        SizedBox(
                          height: height * .7,
                          width: width,
                          child: _riveController != null
                              ? rive.RiveWidget(
                                  controller: _riveController!,
                                  fit: rive.Fit.cover,
                                )
                              : const SizedBox.shrink(),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                    padding: const EdgeInsets.only(top: 64),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          textScaler: getAdaptiveTextScaler(context),
                                          "Welcome, \nLet's Get Started",
                                          style: CustomTypography()
                                              .headlineLarge(
                                                  color:
                                                      CustomColors.textWhite),
                                        ),
                                        const SizedBox(
                                          height: 16,
                                        ),
                                        Text(
                                          textScaler: getAdaptiveTextScaler(context),
                                          "Congratulations! ${Strings.confetti} You are all set! Your participation is invaluable to our research. We're thrilled to have you on board!",
                                          style: CustomTypography().bodyLarge(
                                              color: CustomColors.textWhite),
                                        ),
                                      ],
                                    )),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: bottomPadding > 0
                    ? bottomPadding + 16
                    : (isIos ? 34 + 16 : 16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Image.asset(
                  //   "assets/images/finish_image.png",
                  //   width: width,
                  // ),
                  // const SizedBox(
                  //   height: 38,
                  // ),
                  CustomFlatButton(
                    onClick: () => _next(context),
                    text: "Let's Do It!",
                    color: CustomColors.fillWhite,
                    textColor: CustomColors.productNormalActive,
                  )
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _next(BuildContext context) async {
    await PreferenceService().setBoolPreference(key: 'setup', value: true);
    // Onboarding just finish so skip the experiment update for today.
    await SetupRepository().markExperimentUpToDate();
    final start = DateTime.fromMillisecondsSinceEpoch(
        await PreferenceService().getIntPreference(key: 'startDate') ?? 0);

    await PendoService.track("FinishOnBoarding",
        {"datetime": DateTime.now().toString(), "startDate": start.toString()});

    if (context.mounted) {
      track(timer.stop(), "Finished");
      RouteService().navigate(null, context: context, current: 'finish');
    }
  }

  track(int spent, String status) async {
    await PendoService.track("Finish",
        {"time_on_page": spent, "status": status, "Font Scaler": "$scaler"});
  }
}
