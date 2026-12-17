import 'package:audio_diaries_flutter/core/utils/types.dart';
import 'package:audio_diaries_flutter/screens/diary/data/condition.dart';
import 'package:audio_diaries_flutter/screens/diary/data/diary.dart';
import 'package:audio_diaries_flutter/screens/diary/data/prompt.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/answer.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/diary_entity.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/repository/prompt_repository.dart';
import 'package:audio_diaries_flutter/screens/diary/presentation/cubit/session/diary_session_cubit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart' show Fake;

import '../../../../../dummy_data.dart';

/// Keeps each prompt's answer in memory, standing in for ObjectBox.
class _FakePromptRepository extends Fake implements PromptRepository {
  _FakePromptRepository(this.prompts);

  final List<PromptModel> prompts;
  final Map<int, Answer> stored = {};
  bool failSaves = false;
  bool throwOnSave = false;

  PromptModel _withAnswer(int id) {
    final prompt = prompts.firstWhere((p) => p.id == id);
    return prompt.copyWith(answer: stored[id]);
  }

  @override
  ({List<PromptModel> prompts, Map<int, Answer> answers}) loadSession(
      DiaryModel diary) {
    return (
      prompts: [for (final p in prompts) _withAnswer(p.id)],
      answers: {
        for (final p in prompts)
          if (stored[p.id]?.hasContent ?? false) p.questionNumber: stored[p.id]!
      },
    );
  }

  @override
  PromptModel loadPromptWithAnswer(DiaryModel diary, int promptId) =>
      _withAnswer(promptId);

  @override
  bool saveResponse(
      {required Diary diary,
      required PromptModel prompt,
      required dynamic response,
      required String type,
      int? index}) {
    if (throwOnSave) throw StateError('write failed');
    if (failSaves) return false;
    stored[prompt.id] =
        Answer(id: prompt.id, date: DateTime(2026), response: ['$response']);
    return true;
  }

  @override
  Future<void> clearAnswer(DiaryModel diary, PromptModel prompt) async {
    stored[prompt.id]?.response = null;
  }

  @override
  Future<bool> removeResponse(Diary diary, PromptModel prompt, String? path,
      {int? index}) async {
    stored[prompt.id]?.response = [];
    return true;
  }
}

PromptModel _prompt(int number, {List<PromptCondition>? conditions}) =>
    PromptModel(
      id: 10 + number,
      questionNumber: number,
      question: 'Q$number',
      responseType: ResponseType.text,
      required: true,
      multipleAnswer: false,
      conditions: conditions,
    );

void main() {
  // Q2 shows when Q1 is "Yes"; Q3 shows when Q2 is answered.
  final q1 = _prompt(1);
  final q2 = _prompt(2, conditions: [
    PromptCondition(
        targetPrompt: 1,
        conditionType: ConditionType.equals,
        expectedValue: 'Yes'),
  ]);
  final q3 = _prompt(3, conditions: [
    PromptCondition(targetPrompt: 2, conditionType: ConditionType.answered),
  ]);

  late _FakePromptRepository repository;
  late DiarySessionCubit cubit;

  List<int> visibleIds() => (cubit.state as DiarySessionReady)
      .visiblePrompts
      .map((p) => p.id)
      .toList();

  PromptModel visible(PromptModel prompt) => (cubit.state as DiarySessionReady)
      .visiblePrompts
      .firstWhere((p) => p.id == prompt.id);

  setUp(() {
    repository = _FakePromptRepository([q1, q2, q3]);
    cubit = DiarySessionCubit(repository: repository);
    cubit.init(createTestDiaryModel(prompts: []));
  });

  tearDown(() => cubit.close());

  Future<void> answer(PromptModel prompt, String value) =>
      cubit.saveAnswer(prompt: visible(prompt), response: value, type: 'other');

  test('a question that comes back after its branch closed shows up empty',
      () async {
    await answer(q1, 'Yes');
    await answer(q2, 'Went for a walk');
    expect(visibleIds(), [q1.id, q2.id, q3.id]);

    await answer(q1, 'No');
    expect(visibleIds(), [q1.id]);
    expect(repository.stored[q2.id]?.hasContent, isFalse);

    await answer(q1, 'Yes');
    expect(visibleIds(), [q1.id, q2.id]);
    expect(visible(q2).answer?.hasContent ?? false, isFalse);
  });

  test('removing an answer also clears the answers that depended on it',
      () async {
    await answer(q1, 'Yes');
    await answer(q2, 'Went for a walk');
    await answer(q3, 'It helped');

    await cubit.removeAnswer(prompt: visible(q1), path: null, index: 0);

    expect(visibleIds(), [q1.id]);
    expect(repository.stored[q2.id]?.hasContent, isFalse);
    expect(repository.stored[q3.id]?.hasContent, isFalse);
  });

  test('a save that is refused reports a failure for that question', () async {
    repository.failSaves = true;
    final states = <DiarySessionState>[];
    final sub = cubit.stream.listen(states.add);

    await answer(q1, 'Yes');
    await answer(q1, 'Yes');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    final failures = states.whereType<DiarySessionSaveFailed>().toList();
    expect(failures, hasLength(2));
    expect(failures.every((f) => f.promptId == q1.id), isTrue);
    expect(repository.stored, isEmpty);
  });

  test('a save that throws reports a failure too', () async {
    repository.throwOnSave = true;
    final states = <DiarySessionState>[];
    final sub = cubit.stream.listen(states.add);

    await answer(q1, 'Yes');
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(states.whereType<DiarySessionSaveFailed>(), hasLength(1));
  });
}
