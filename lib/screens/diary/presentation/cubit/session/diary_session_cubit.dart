import 'dart:developer' as dev;

import 'package:audio_diaries_flutter/screens/diary/data/diary.dart';
import 'package:audio_diaries_flutter/screens/diary/data/prompt.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/answer.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/entities/diary_entity.dart';
import 'package:audio_diaries_flutter/screens/diary/domain/repository/prompt_repository.dart';
import 'package:audio_diaries_flutter/services/crashlytics_service.dart';
import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

part 'diary_session_state.dart';

class DiarySessionCubit extends Cubit<DiarySessionState> {
  DiarySessionCubit({PromptRepository? repository})
      : _injectedRepository = repository,
        super(const DiarySessionLoading());

  final PromptRepository? _injectedRepository;
  late final PromptRepository _repository =
      _injectedRepository ?? PromptRepository();

  DiaryModel? _diary;
  List<PromptModel> _allPrompts = [];
  Map<int, Answer> _answers = {};
  int _saveFailures = 0;

  void init(DiaryModel diary) {
    _diary = diary;
    emit(const DiarySessionLoading());

    try {
      final session = _repository.loadSession(diary);
      _allPrompts = session.prompts;
      _answers = session.answers;
      emit(DiarySessionReady(visiblePrompts: _computeVisible()));
    } catch (e, stackTrace) {
      CrashlyticsService()
          .recordError(e, stackTrace, reason: 'DiarySessionCubit.init');
      emit(DiarySessionError(e.toString()));
    }
  }

  Future<void> saveAnswer({
    required PromptModel prompt,
    required dynamic response,
    required String type,
    int? index,
  }) async {
    if (_diary == null) return;

    try {
      final saved = _repository.saveResponse(
        diary: Diary.fromModel(_diary!),
        prompt: prompt,
        response: response,
        type: type,
        index: index,
      );

      if (!saved) {
        _emitSaveFailed(prompt.id);
        return;
      }

      final refreshed = _repository.loadPromptWithAnswer(_diary!, prompt.id);
      _updateCache(refreshed);
      await _clearClosedBranches();

      emit(DiarySessionResponseSaved(
        promptId: prompt.id,
        updatedPrompt: refreshed,
      ));
      emit(DiarySessionReady(visiblePrompts: _computeVisible()));
    } catch (e, stackTrace) {
      CrashlyticsService()
          .recordError(e, stackTrace, reason: 'DiarySessionCubit.saveAnswer');
      dev.log('Error saving answer: $e', name: 'DiarySessionCubit');
      _emitSaveFailed(prompt.id);
    }
  }

  Future<void> removeAnswer({
    required PromptModel prompt,
    required String? path,
    int? index,
  }) async {
    if (_diary == null) return;

    try {
      final removed = await _repository.removeResponse(
        Diary.fromModel(_diary!),
        prompt,
        path,
        index: index,
      );

      if (!removed) return;

      final refreshed = _repository.loadPromptWithAnswer(_diary!, prompt.id);
      _updateCache(refreshed);
      await _clearClosedBranches();

      emit(DiarySessionResponseDeleted(promptId: prompt.id));
      emit(DiarySessionReady(visiblePrompts: _computeVisible()));
    } catch (e, stackTrace) {
      CrashlyticsService()
          .recordError(e, stackTrace, reason: 'DiarySessionCubit.removeAnswer');
    }
  }

  /// Walks the prompts in question order and clears the answers of any whose
  /// conditions no longer hold (a branch the participant has left), so they
  /// are not shown, summarised or submitted, and cannot keep later
  /// conditions true. The cache is refreshed too, so a question that comes
  /// back later shows up empty.
  Future<void> _clearClosedBranches() async {
    for (final p in _allPrompts.toList()) {
      if (_answers.containsKey(p.questionNumber) && !p.shouldShow(_answers)) {
        final fresh = _repository.loadPromptWithAnswer(_diary!, p.id);
        await _repository.clearAnswer(_diary!, fresh);
        _updateCache(_repository.loadPromptWithAnswer(_diary!, p.id));
        _answers.remove(p.questionNumber);
      }
    }
  }

  void _emitSaveFailed(int promptId) {
    _saveFailures++;
    emit(DiarySessionSaveFailed(promptId: promptId, attempt: _saveFailures));
    emit(DiarySessionReady(visiblePrompts: _computeVisible()));
  }

  List<PromptModel> _computeVisible() {
    return _allPrompts.where((p) => p.shouldShow(_answers)).toList();
  }

  void _updateCache(PromptModel refreshed) {
    final idx = _allPrompts.indexWhere((p) => p.id == refreshed.id);
    if (idx >= 0) _allPrompts[idx] = refreshed;

    final answer = refreshed.answer;
    if (answer != null && answer.hasContent) {
      _answers[refreshed.questionNumber] = answer;
    } else {
      _answers.remove(refreshed.questionNumber);
    }
  }
}
