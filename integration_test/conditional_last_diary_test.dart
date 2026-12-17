// Conditional prompts and opening a diary from its card.
//
// DiaryCard.navigateToDiary works out where to resume (getIndexOfLastAnsweredPrompt)
// before it opens the diary. PromptRepository.load used to skip a hidden
// conditional prompt by loading the prompt with the next ObjectBox id, which
// belongs to another diary, or to none for the last diary saved: then the tap
// threw and did nothing. These tests run against a real ObjectBox store on a
// device or simulator:
//   flutter test integration_test/conditional_last_diary_test.dart -d <device>
import 'dart:convert';

import 'package:audio_diaries_flutter/core/database/object_box.dart';
import 'package:audio_diaries_flutter/core/utils/types.dart';
import 'package:audio_diaries_flutter/main.dart' as app;
import 'package:audio_diaries_flutter/objectbox.g.dart';
import 'package:audio_diaries_flutter/screens/diary/data/diary.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/answer.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/diary_entity.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/prompt_entity.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/repository/diary_repository.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/repository/prompt_repository.dart';
import 'package:audio_diaries_flutter/screens/diary/presentation/cubit/session/diary_session_cubit.dart';
import 'package:audio_diaries_flutter/theme/components/cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// A prompt to save: its question number, and its conditions as stored.
class P {
  final int q;
  final String? conditions;
  final int? logic;
  const P(this.q, {this.conditions, this.logic});
}

/// Conditions JSON, as the server sends it and ObjectBox stores it.
String cond(int target, String type, [Object? expected]) => jsonEncode([
      {
        'target_question_number': target,
        'condition_type': type,
        'expected_value': expected,
      }
    ]);

String conds(List<List<Object?>> list) => jsonEncode([
      for (final c in list)
        {
          'target_question_number': c[0],
          'condition_type': c[1],
          'expected_value': c.length > 2 ? c[2] : null,
        }
    ]);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late Box<Diary> diaryBox;
  late Box<Prompt> promptBox;
  late Box<Answer> answerBox;
  final diaries = <int>[];
  final prompts = <int>[];
  final answers = <int>[];

  setUpAll(() async {
    app.objectbox = await ObjectBox.create();
    diaryBox = Box<Diary>(app.objectbox.store);
    promptBox = Box<Prompt>(app.objectbox.store);
    answerBox = Box<Answer>(app.objectbox.store);
  });

  tearDown(() {
    answerBox.removeMany(answers);
    promptBox.removeMany(prompts);
    diaryBox.removeMany(diaries);
    answers.clear();
    prompts.clear();
    diaries.clear();
  });

  tearDownAll(() => app.objectbox.store.close());

  /// Saves a diary and its prompts in the order given (ObjectBox ids follow
  /// that order), like the app does when it sets up a study.
  Diary saveDiary(String name, List<P> specs,
      {int currentEntry = 0, List<int>? activeDays}) {
    final now = DateTime.now();
    final diary = Diary(
      studyID: 1,
      name: name,
      start: now.subtract(const Duration(hours: 1)),
      due: now.add(const Duration(hours: 5)),
      end: now.add(const Duration(hours: 5)),
      entries: 2,
      currentEntry: currentEntry,
      deadline: '',
      notifications: '[]',
      activeDays: activeDays,
      submissions: null,
      completions: null,
    );
    diaries.add(diaryBox.put(diary));

    for (final s in specs) {
      final prompt = Prompt(
        questionNumber: s.q,
        question: '$name Q${s.q}',
        responseType: ResponseType.text,
        conditions: s.conditions,
        conditionLogic: s.logic,
      );
      prompt.diary.target = diary;
      prompts.add(promptBox.put(prompt));
    }
    return diary;
  }

  /// The diary as the home screen hands it to DiaryCard.
  DiaryModel model(Diary diary) => DiaryModel.fromEntity(diaryBox.get(diary.id)!);

  Prompt promptOf(Diary diary, int q) => promptBox
      .getAll()
      .firstWhere((p) => p.diary.targetId == diary.id && p.questionNumber == q);

  /// Saves an answer for the next entry of the prompt.
  void answer(Diary diary, int q, String response) {
    final answer = Answer(id: 0, date: DateTime.now(), response: [response]);
    answer.prompt.target = promptOf(diary, q);
    answers.add(answerBox.put(answer));
  }

  Future<int> resume(Diary diary) =>
      DiaryRepository().getIndexOfLastAnsweredPrompt(model(diary));

  final plain3 = [const P(1), const P(2), const P(3)];

  group('opening from the card (resume index never throws)', () {
    testWidgets('regular diary saved last', (tester) async {
      saveDiary('Regular', plain3);
      final last = saveDiary('Regular last', plain3);
      expect(await resume(last), 0);
    });

    testWidgets('conditional diary saved last, hidden final question',
        (tester) async {
      saveDiary('Regular', plain3);
      final last = saveDiary('Conditional last',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);
      expect(await resume(last), 0);
    });

    testWidgets('conditional diary saved last, several hidden at the end',
        (tester) async {
      saveDiary('Regular', plain3);
      final last = saveDiary('Conditional last', [
        const P(1),
        P(2, conditions: cond(1, 'equals', 'yes')),
        P(3, conditions: cond(1, 'equals', 'yes')),
        P(4, conditions: cond(2, 'answered')),
      ]);
      expect(await resume(last), 0);
    });

    testWidgets('only diary in the store, every question but Q1 hidden',
        (tester) async {
      final only = saveDiary('Only', [
        const P(1),
        P(2, conditions: cond(1, 'answered')),
        P(3, conditions: cond(1, 'answered')),
      ]);
      expect(await resume(only), 0);
    });

    testWidgets('first question conditional on a later one (always hidden)',
        (tester) async {
      final only = saveDiary('Odd', [
        P(1, conditions: cond(2, 'answered')),
        const P(2),
      ]);
      expect(await resume(only), 0);
    });

    testWidgets('condition targets a question that does not exist',
        (tester) async {
      final last = saveDiary('Missing target',
          [const P(1), P(2, conditions: cond(99, 'answered'))]);
      expect(await resume(last), 0);
    });

    testWidgets('empty conditions list counts as no conditions', (tester) async {
      final last = saveDiary('Empty conds', [const P(1), const P(2, conditions: '[]')]);
      expect(await resume(last), 0);
    });

    testWidgets('OR and AND conditions on the last diary', (tester) async {
      final last = saveDiary('Logic', [
        const P(1),
        const P(2),
        P(3,
            conditions: conds([
              [1, 'equals', 'a'],
              [2, 'equals', 'b'],
            ]),
            logic: ConditionLogic.or.index),
        P(4,
            conditions: conds([
              [1, 'equals', 'a'],
              [2, 'equals', 'b'],
            ]),
            logic: ConditionLogic.and.index),
      ]);
      expect(await resume(last), 0);
    });

    testWidgets('two conditional diaries saved last, both open',
        (tester) async {
      saveDiary('Regular', plain3);
      final a = saveDiary('Conditional A',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);
      final b = saveDiary('Conditional B',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);
      expect(await resume(a), 0);
      expect(await resume(b), 0);
    });

    testWidgets('diary with no prompts', (tester) async {
      final empty = saveDiary('Empty', []);
      expect(await resume(empty), 0);
    });
  });

  group('resume index points into the diary itself', () {
    testWidgets('ignores answers in the diary saved after it', (tester) async {
      // The old skip loaded the next diary's Q1 in place of hidden Q2, so an
      // answer there made this diary resume on Q2.
      final first = saveDiary('Conditional first',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);
      final next = saveDiary('Next', plain3);
      answer(next, 1, 'answer in another diary');
      expect(await resume(first), 0);
    });

    testWidgets('Q1 answered, Q2 now visible but unanswered', (tester) async {
      final d = saveDiary('D', [const P(1), P(2, conditions: cond(1, 'answered'))]);
      answer(d, 1, 'hello');
      expect(await resume(d), 0);
    });

    testWidgets('Q1 and conditional Q2 answered', (tester) async {
      final d = saveDiary('D', [const P(1), P(2, conditions: cond(1, 'answered'))]);
      answer(d, 1, 'hello');
      answer(d, 2, 'world');
      expect(await resume(d), 1);
    });

    testWidgets('answer after a hidden question resumes past it',
        (tester) async {
      final d = saveDiary('D', [
        const P(1),
        P(2, conditions: cond(1, 'equals', 'yes')),
        const P(3),
      ]);
      answer(d, 1, 'no');
      answer(d, 3, 'done');
      expect(await resume(d), 2);
    });

    testWidgets('answers of another entry are not counted', (tester) async {
      final d = saveDiary('D', plain3, currentEntry: 1);
      answer(d, 1, 'entry 0 only');
      answer(d, 2, 'entry 0 only');
      expect(await resume(d), 0);
    });

    testWidgets('prompts saved out of question order', (tester) async {
      final d = saveDiary('Out of order', [const P(3), const P(1), const P(2)]);
      answer(d, 2, 'answered');
      final index = await resume(d);
      expect(model(d).prompts[index].questionNumber, 2);
    });
  });

  group('load returns the prompt asked for', () {
    testWidgets('hidden conditional prompt of the last diary', (tester) async {
      final last = saveDiary('Conditional last',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);
      final hidden = promptOf(last, 2);
      final loaded = PromptRepository().load(model(last), hidden.id);
      expect(loaded.id, hidden.id);
      expect(loaded.questionNumber, 2);
    });

    testWidgets('hidden conditional prompt of an earlier diary', (tester) async {
      final first = saveDiary('Conditional first',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);
      saveDiary('Next', plain3);
      final hidden = promptOf(first, 2);
      final loaded = PromptRepository().load(model(first), hidden.id);
      expect(loaded.id, hidden.id);
      expect(loaded.question, 'Conditional first Q2');
    });

    testWidgets('attaches the answer of the current entry', (tester) async {
      final d = saveDiary('D', [const P(1), P(2, conditions: cond(1, 'answered'))]);
      answer(d, 2, 'kept');
      final loaded = PromptRepository().load(model(d), promptOf(d, 2).id);
      expect(loaded.answer?.response, ['kept']);
    });

    testWidgets('loadAll lists every prompt of the diary once', (tester) async {
      final d = saveDiary('D', [
        const P(1),
        P(2, conditions: cond(1, 'answered')),
        P(3, conditions: cond(1, 'answered')),
      ]);
      saveDiary('Next', plain3);
      final all = await PromptRepository().loadAll(model(d));
      expect(all.map((p) => p.questionNumber), [1, 2, 3]);
      expect(all.map((p) => p.id).toSet().length, 3);
    });
  });

  group('the diary page still hides questions', () {
    testWidgets('last conditional diary: Q2 hidden until Q1 answered',
        (tester) async {
      saveDiary('Regular', plain3);
      final last = saveDiary('Conditional last',
          [const P(1), P(2, conditions: cond(1, 'answered'))]);

      final cubit = DiarySessionCubit()..init(model(last));
      final ready = cubit.state as DiarySessionReady;
      expect(ready.visiblePrompts.map((p) => p.questionNumber), [1]);
      await cubit.close();

      answer(last, 1, 'hello');
      final after = DiarySessionCubit()..init(model(last));
      expect((after.state as DiarySessionReady)
          .visiblePrompts
          .map((p) => p.questionNumber), [1, 2]);
      await after.close();
    });

    testWidgets('equals: branch follows the answer', (tester) async {
      final d = saveDiary('Branch', [
        const P(1),
        P(2, conditions: cond(1, 'equals', 'yes')),
        P(3, conditions: cond(1, 'equals', 'no')),
      ]);
      answer(d, 1, 'no');
      final cubit = DiarySessionCubit()..init(model(d));
      expect((cubit.state as DiarySessionReady)
          .visiblePrompts
          .map((p) => p.questionNumber), [1, 3]);
      await cubit.close();
    });
  });

  // ---------------------------------------------------------------------
  // Tapping the card itself, against the real database. '/NewDiaryPage' is a
  // stand-in page that records the arguments it was opened with.
  // ---------------------------------------------------------------------
  group('tapping the diary card', () {
    Map<dynamic, dynamic>? openedWith;

    Future<void> pumpCard(WidgetTester tester, DiaryModel diary,
        {bool hasDiaryPage = true,
        Future<int> Function(DiaryModel)? resumeIndex}) async {
      openedWith = null;
      await tester.pumpWidget(ScreenUtilInit(
        designSize: const Size(1080, 1920),
        minTextAdapt: true,
        builder: (context, _) => MaterialApp(
          routes: {
            if (hasDiaryPage)
              '/NewDiaryPage': (context) {
                openedWith = ModalRoute.of(context)!.settings.arguments
                    as Map<dynamic, dynamic>;
                return const Scaffold(body: Text('Diary page'));
              },
          },
          home: Scaffold(
            body: DiaryCard(
              diary: diary,
              refresh: (_) {},
              pageName: 'test',
              resumeIndex: resumeIndex,
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    /// Unmounts the card, so its refresh timer is cancelled.
    Future<void> unmount(WidgetTester tester) =>
        tester.pumpWidget(const SizedBox());

    testWidgets('conditional diary saved last opens at its first question',
        (tester) async {
      saveDiary('Before', plain3);
      final last = saveDiary('Last', [
        const P(1),
        P(2, conditions: cond(1, 'equals', 'yes')),
      ]);

      await pumpCard(tester, model(last));
      await tester.tap(find.text('Last'));
      await tester.pumpAndSettle();

      expect(find.text('Diary page'), findsOneWidget);
      expect(openedWith?['index'], 0);
      expect((openedWith?['diary'] as DiaryModel).id, last.id);
      expect(find.byType(SnackBar), findsNothing);
      await unmount(tester);
    });

    testWidgets('answered diary opens where the participant left off',
        (tester) async {
      final d = saveDiary('Half done', plain3);
      answer(d, 1, 'a');
      answer(d, 2, 'b');

      await pumpCard(tester, model(d));
      await tester.tap(find.text('Half done'));
      await tester.pumpAndSettle();

      expect(openedWith?['index'], 1);
      expect(find.byType(SnackBar), findsNothing);
      await unmount(tester);
    });

    testWidgets(
        'if the resume place fails, a toast says so and the diary still opens',
        (tester) async {
      final d = saveDiary('Resume fails', plain3);

      await pumpCard(tester, model(d),
          resumeIndex: (_) async => throw StateError('Prompt 999 not found'));
      await tester.tap(find.text('Resume fails'));
      await tester.pumpAndSettle();

      expect(find.text('Diary page'), findsOneWidget);
      expect(openedWith?['index'], 0);
      expect(find.text(diaryResumeFailedMessage), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('if the diary cannot open, a toast says so', (tester) async {
      final d = saveDiary('Cannot open', plain3);

      await pumpCard(tester, model(d), hasDiaryPage: false);
      await tester.tap(find.text('Cannot open'));
      await tester.pumpAndSettle();

      expect(find.text('Diary page'), findsNothing);
      expect(find.text('Cannot open'), findsOneWidget);
      expect(find.text(diaryOpenFailedMessage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });

    testWidgets('empty active days: the card is open and the tap works',
        (tester) async {
      final d = saveDiary('Empty days', plain3, activeDays: []);

      await pumpCard(tester, model(d));
      expect(find.byIcon(Icons.keyboard_arrow_right_rounded), findsOneWidget);
      await tester.tap(find.text('Empty days'));
      await tester.pumpAndSettle();

      expect(find.text('Diary page'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('today among the active days: the card is open',
        (tester) async {
      final d = saveDiary('Today on', plain3,
          activeDays: [DateTime.now().weekday]);

      await pumpCard(tester, model(d));
      await tester.tap(find.text('Today on'));
      await tester.pumpAndSettle();

      expect(find.text('Diary page'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('today not among the active days: the card stays closed',
        (tester) async {
      final other = DateTime.now().weekday % 7 + 1;
      final d = saveDiary('Today off', plain3, activeDays: [other]);

      await pumpCard(tester, model(d));
      expect(find.byIcon(Icons.keyboard_arrow_right_rounded), findsNothing);
      await tester.tap(find.text('Today off'));
      await tester.pumpAndSettle();

      expect(find.text('Diary page'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      await unmount(tester);
    });
  });
}
