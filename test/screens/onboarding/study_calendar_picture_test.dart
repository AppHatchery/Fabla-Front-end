import 'package:audio_diaries_flutter/core/usecases/calendar.dart';
import 'package:audio_diaries_flutter/core/utils/statuses.dart';
import 'package:audio_diaries_flutter/screens/diary/data/diary.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/repository/diary_repository.dart';
import 'package:audio_diaries_flutter/screens/home/data/incentive.dart';
import 'package:audio_diaries_flutter/screens/home/data/study.dart';
import 'package:audio_diaries_flutter/screens/onboarding/presentation/widgets/fabio_speech_bubble.dart';
import 'package:audio_diaries_flutter/screens/onboarding/presentation/widgets/study_calendar_picture.dart';
import 'package:audio_diaries_flutter/theme/custom_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../../dummy_data.dart';

class _FakeRepository extends Mock implements DiaryRepository {}

final today = DateTime(2026, 12, 17);

StudyModel study(int id, {int daily = 0, int weekly = 1}) => StudyModel(
      id: id,
      studyId: id,
      name: 'Study $id',
      experimentCode: 'TEST',
      color: null,
      goals: Goal(daily: daily, weekly: weekly),
      incentive:
          Incentive(amount: 0, bonus: 0, currency: 'USD', threshold: 0),
    );

/// A one-day diary for [studyID] on [day].
DiaryModel diaryOn(DateTime day, {int studyID = 1, int id = 1}) =>
    createTestDiaryModel(
      id: id,
      studyID: studyID,
      start: day.add(const Duration(hours: 9)),
      end: day.add(const Duration(hours: 23)),
      activeDays: const [],
      status: DiaryStatus.idle,
    );

Future<void> pumpPicture(
  WidgetTester tester, {
  List<DiaryModel> diaries = const [],
  List<StudyModel> studies = const [],
  Size screen = const Size(390, 844),
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = screen;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final repository = _FakeRepository();
  when(() => repository.getAllDiaries()).thenReturn(diaries);
  when(() => repository.getAllStudies()).thenReturn(studies);

  await tester.pumpWidget(
    ScreenUtilInit(
      designSize: const Size(360, 690),
      builder: (_, __) => MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    StudyCalendarPicture(repository: repository, today: today),
                    const SizedBox(height: 24),
                    const StudyCalendarLegend(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('studyDayDotColor', () {
    Color? dot(DateTime day, List<DiaryModel> diaries,
            List<StudyModel> studies) =>
        studyDayDotColor(
          day: day,
          today: today,
          events: getCalendarEvents(diaries),
          diaries: diaries,
          studies: studies,
        );

    test('no diary that day: no dot', () {
      expect(dot(DateTime(2026, 12, 24), [], [study(1)]), isNull);
    });

    test('upcoming diary counting toward a goal: blue dot', () {
      final day = DateTime(2026, 12, 24);
      expect(dot(day, [diaryOn(day)], [study(1)]), CustomColors.productNormal);
    });

    test('today counts as upcoming', () {
      expect(dot(today, [diaryOn(today)], [study(1)]),
          CustomColors.productNormal);
    });

    test('optional diary (study without goals): no dot', () {
      final day = DateTime(2026, 12, 24);
      expect(dot(day, [diaryOn(day)], [study(1, daily: 0, weekly: 0)]),
          isNull);
    });

    test('diary from a study we do not have: no dot, no crash', () {
      final day = DateTime(2026, 12, 24);
      expect(dot(day, [diaryOn(day, studyID: 9)], [study(1)]), isNull);
    });

    test('past diary: muted dot', () {
      final day = DateTime(2026, 12, 10);
      expect(dot(day, [diaryOn(day)], [study(1)]), CustomColors.greyLight);
    });
  });

  group('StudyCalendarPicture', () {
    setUpAll(() => registerFallbackValue(DateTime(2026)));

    testWidgets('shows the current month as a picture with the pin',
        (tester) async {
      await pumpPicture(tester);
      expect(find.text('DECEMBER'), findsOneWidget);
      expect(find.text('2026'), findsOneWidget);
      expect(find.text('MON'), findsOneWidget);
      expect(find.text('SUN'), findsOneWidget);
      expect(find.byType(CalendarPin), findsOneWidget);
    });

    testWidgets('only the month arrows can be tapped', (tester) async {
      await pumpPicture(tester, diaries: [diaryOn(DateTime(2026, 12, 24))],
          studies: [study(1)]);
      expect(find.byType(IconButton), findsNWidgets(2));
      expect(find.byType(InkWell), findsNWidgets(2));
      expect(
        find.descendant(
            of: find.byType(Table), matching: find.byType(GestureDetector)),
        findsNothing,
      );
    });

    testWidgets('arrows move between months', (tester) async {
      await pumpPicture(tester);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pump();
      expect(find.text('JANUARY'), findsOneWidget);
      expect(find.text('2027'), findsOneWidget);

      await tester.tap(find.byTooltip('Previous month'));
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pump();
      expect(find.text('NOVEMBER'), findsOneWidget);
      expect(find.text('2026'), findsOneWidget);
    });

    testWidgets('dots the days with diaries and tells screen readers',
        (tester) async {
      final handle = tester.ensureSemantics();
      await pumpPicture(
        tester,
        diaries: [
          diaryOn(DateTime(2026, 12, 24), id: 1),
          diaryOn(DateTime(2026, 12, 31), id: 2),
        ],
        studies: [study(1)],
      );
      expect(find.byKey(const ValueKey('dot-24')), findsOneWidget);
      expect(find.byKey(const ValueKey('dot-31')), findsOneWidget);
      expect(find.byKey(const ValueKey('dot-25')), findsNothing);
      expect(
        find.bySemanticsLabel(RegExp(
            r'December 2026: diaries on December 24, December 31')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('legend explains the blue dot', (tester) async {
      await pumpPicture(tester);
      expect(find.text('At least one diary due that day'), findsOneWidget);
    });

    const screens = {
      'iPhone SE (320x568)': Size(320, 568),
      'iPhone 13 mini (375x812)': Size(375, 812),
    };
    for (final screen in screens.entries) {
      for (final scale in [1.0, 2.0, 3.1]) {
        testWidgets('lays out without overflow on ${screen.key} at ${scale}x',
            (tester) async {
          final errors = <FlutterErrorDetails>[];
          final previous = FlutterError.onError;
          FlutterError.onError = errors.add;
          try {
            await pumpPicture(tester,
                diaries: [diaryOn(DateTime(2026, 12, 24))],
                studies: [study(1)],
                screen: screen.value,
                textScale: scale);
          } finally {
            FlutterError.onError = previous;
          }
          expect(errors.map((e) => e.exceptionAsString()), isEmpty);
        });
      }
    }
  });

  testWidgets('FabioSpeechBubble shows its text and reads as Fabio speaking',
      (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(ScreenUtilInit(
      designSize: const Size(360, 690),
      builder: (_, __) => const MaterialApp(
        home: Scaffold(
            body: FabioSpeechBubble(
                text: 'All set Kind Fig, here is your study schedule!')),
      ),
    ));
    expect(find.text('All set Kind Fig, here is your study schedule!'),
        findsOneWidget);
    expect(
        find.bySemanticsLabel(
            'Fabio says: All set Kind Fig, here is your study schedule!'),
        findsOneWidget);
    handle.dispose();
  });
}
