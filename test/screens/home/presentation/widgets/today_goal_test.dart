import 'package:audio_diaries_flutter/core/usecases/daily_goal_service.dart'
    show DailyGoalData;
import 'package:audio_diaries_flutter/core/utils/statuses.dart';
import 'package:audio_diaries_flutter/screens/diary/data/diary.dart';
import 'package:audio_diaries_flutter/screens/home/data/incentive.dart';
import 'package:audio_diaries_flutter/screens/home/data/study.dart';
import 'package:audio_diaries_flutter/screens/home/presentation/widgets/today_goal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('goalTitle', () {
    test('one ring is a single goal', () {
      expect(goalTitle(1), "Today's Goal");
    });

    test('more than one ring is plural', () {
      expect(goalTitle(2), "Today's Goals");
      expect(goalTitle(5), "Today's Goals");
    });

    test('no rings falls back to the singular', () {
      expect(goalTitle(0), "Today's Goal");
    });
  });

  group('DailyGoalEntries', () {
    StudyModel study(int id, String name) => StudyModel(
          id: id,
          studyId: id,
          name: name,
          experimentCode: 'test',
          color: Colors.blue,
          goals: Goal(daily: 1, weekly: 1),
          incentive:
              Incentive(amount: 0, bonus: 0, currency: r'$', threshold: 0),
        );

    DailyGoalData goal(int studyId, int completed, int target) {
      final now = DateTime.now();
      return DailyGoalData(
        diaries: [
          DiaryModel(
            id: studyId,
            studyID: studyId,
            name: 'Diary $studyId',
            prompts: const [],
            tags: null,
            status: DiaryStatus.idle,
            due: now.add(const Duration(hours: 1)),
            start: now,
            entries: 1,
            currentEntry: 0,
            end: now.add(const Duration(days: 1)),
            notifications: const [],
            activeDays: null,
            submissions: null,
            completions: null,
          ),
        ],
        completed: completed,
        target: target,
        progress: target == 0 ? 0 : completed / target,
      );
    }

    Future<void> pump(
        WidgetTester tester, Map<StudyModel, DailyGoalData> data) async {
      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(390, 844),
        builder: (_, __) => MaterialApp(
          home: Scaffold(body: DailyGoalEntries(goalData: data)),
        ),
      ));
      await tester.pumpAndSettle();
    }

    List<String> labels(WidgetTester tester) => tester
        .widgetList<Text>(find.byKey(const Key('displayText')))
        .map((t) => t.data!)
        .toList();

    testWidgets('labels have no | separators', (tester) async {
      await pump(tester, {
        study(1, 'Alpha'): goal(1, 1, 2),
        study(2, 'Beta'): goal(2, 0, 1),
        study(3, 'Gamma'): goal(3, 3, 3),
      });

      expect(labels(tester), ['Alpha: 1/2', 'Beta: 0/1', 'Gamma: 3/3']);
      expect(find.textContaining('|'), findsNothing);
    });

    testWidgets('labels are spaced apart instead', (tester) async {
      await pump(tester, {
        study(1, 'Alpha'): goal(1, 1, 2),
        study(2, 'Beta'): goal(2, 0, 1),
      });

      expect(tester.widget<Wrap>(find.byType(Wrap)).spacing, greaterThan(0));
    });

    testWidgets('a single study shows one plain label', (tester) async {
      await pump(tester, {study(1, 'Solo'): goal(1, 0, 1)});
      expect(labels(tester), ['Solo: 0/1']);
    });
  });
}
