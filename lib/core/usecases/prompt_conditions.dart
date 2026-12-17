import 'package:audio_diaries_flutter/core/utils/types.dart' show ConditionType;
import 'package:audio_diaries_flutter/screens/diary/data/condition.dart'
    show PromptCondition;
import 'package:audio_diaries_flutter/screens/diary/domain/entities/answer.dart';
import 'package:flutter/material.dart' show TimeOfDay;

extension PromptConditionEvaluation on PromptCondition {
  /// Evaluates whether the condition is met based on the provided answer.
  ///
  /// Parameters:
  /// - [answer]: The Answer object to evaluate against the condition.
  ///
  /// Returns:
  /// true if the condition is met, false otherwise.
  bool evaluate(Answer? answer) {
    switch (conditionType) {
      case ConditionType.equals:
        return _evaluateEquals(answer);
      case ConditionType.notEquals:
        return _evaluateNotEquals(answer);
      case ConditionType.contains:
        return _evaluateContains(answer);
      case ConditionType.notContains:
        return _evaluateNotContains(answer);
      case ConditionType.answered:
        return _evaluateAnswered(answer);
      case ConditionType.notAnswered:
        return _evaluateNotAnswered(answer);
      case ConditionType.greaterThan:
        return _evaluateGreaterThan(answer);
      case ConditionType.lessThan:
        return _evaluateLessThan(answer);
      case ConditionType.between:
        return _evaluateBetween(answer);
      case ConditionType.beforeTime:
        return _evaluateBeforeTime(answer);
      case ConditionType.afterTime:
        return _evaluateAfterTime(answer);
    }
  }

  /// Repeatable prompts (e.g. a timer run more than once) store every result
  /// in one "|"-joined string such as "timer| Complete| Complete", which never
  /// equals "Complete" as a whole. So after an exact match, fall back to
  /// matching any single entry.
  bool _evaluateEquals(Answer? answer) {
    if (answer == null || answer.response == null) return false;
    if (answer.response!.isEmpty) return false;

    final expected = expectedValue.toString().trim().toLowerCase();
    final response = answer.response!.first.trim().toLowerCase();

    if (_sameValue(response, expected)) return true;

    return response
        .split('|')
        .any((entry) => _sameValue(entry.trim(), expected));
  }

  /// Equal as text, or as numbers when both sides are numbers: the slider
  /// saves a double's text ("5.0"), which should still equal 5.
  bool _sameValue(String a, String b) {
    if (a == b) return true;
    final x = double.tryParse(a);
    final y = double.tryParse(b);
    return x != null && y != null && x == y;
  }

  bool _evaluateNotEquals(Answer? answer) {
    return !_evaluateEquals(answer);
  }

  /// Multi-select answers are stored as one "/ "-joined string such as
  /// "none/ people/ nothing" (see MultipleQuestion in new_diary.dart).
  /// Splits on the same "/ " separator the app uses, so an option like
  /// "Yes/No" stays whole. Returns the selected options, normalised for
  /// exact comparison.
  Set<String> _selectedOptions(Answer answer) {
    return answer.response!.first
        .toLowerCase()
        .split('/ ')
        .map((entry) => entry.trim())
        .toSet()
      ..remove('');
  }

  /// True when [value] exactly matches one selected option (case-insensitive).
  /// Substrings do not count: "no" does not match "none".
  bool _hasOption(Set<String> options, dynamic value) =>
      options.contains(value.toString().trim().toLowerCase());

  bool _evaluateContains(Answer? answer) {
    if (answer == null || answer.response == null) return false;
    if (answer.response!.isEmpty) return false;

    final options = _selectedOptions(answer);

    // Every value in an expectedValue list must be selected
    if (expectedValue is List) {
      return (expectedValue as List).every((item) => _hasOption(options, item));
    }

    return _hasOption(options, expectedValue);
  }

  bool _evaluateNotContains(Answer? answer) {
    if (answer == null || answer.response == null) return true;
    if (answer.response!.isEmpty) return true;

    final options = _selectedOptions(answer);

    // None of the values in an expectedValue list may be selected
    if (expectedValue is List) {
      return !(expectedValue as List).any((item) => _hasOption(options, item));
    }

    return !_hasOption(options, expectedValue);
  }

  bool _evaluateAnswered(Answer? answer) {
    if (answer == null) return false;

    // An answer whose entries were all removed leaves an empty list.
    final response = answer.response;
    if (response == null || response.isEmpty) return false;
    return response.first.trim().isNotEmpty;
  }

  bool _evaluateNotAnswered(Answer? answer) {
    return !_evaluateAnswered(answer);
  }

  bool _evaluateGreaterThan(Answer? answer) {
    if (answer == null || answer.response == null) return false;

    try {
      double answerValue = _parseNumeric(answer.response!.first);
      double expectedNumeric = _parseNumeric(expectedValue);
      return answerValue > expectedNumeric;
    } catch (e) {
      return false;
    }
  }

  bool _evaluateLessThan(Answer? answer) {
    if (answer == null || answer.response == null) return false;

    try {
      double answerValue = _parseNumeric(answer.response!.first);
      double expectedNumeric = _parseNumeric(expectedValue);
      return answerValue < expectedNumeric;
    } catch (e) {
      return false;
    }
  }

  bool _evaluateBetween(Answer? answer) {
    if (answer == null || answer.response == null) return false;
    if (expectedValue is! Map ||
        !expectedValue.containsKey('min') ||
        !expectedValue.containsKey('max')) {
      return false;
    }

    try {
      double answerValue = _parseNumeric(answer.response!.first);
      double min = _parseNumeric(expectedValue['min']);
      double max = _parseNumeric(expectedValue['max']);
      return answerValue >= min && answerValue <= max;
    } catch (e) {
      return false;
    }
  }

  // ===== TIME COMPARISON CONDITIONS =====

  bool _evaluateBeforeTime(Answer? answer) {
    if (answer == null || answer.response == null) return false;

    try {
      TimeOfDay answerTime = _parseTime(answer.response!.first);
      TimeOfDay expectedTime = _parseTime(expectedValue);
      return _compareTime(answerTime, expectedTime) < 0;
    } catch (e) {
      return false;
    }
  }

  bool _evaluateAfterTime(Answer? answer) {
    if (answer == null || answer.response == null) return false;

    try {
      TimeOfDay answerTime = _parseTime(answer.response!.first);
      TimeOfDay expectedTime = _parseTime(expectedValue);
      return _compareTime(answerTime, expectedTime) > 0;
    } catch (e) {
      return false;
    }
  }

  /// Parses a numeric value from dynamic input.
  /// Supports int, double, and numeric strings.
  double _parseNumeric(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.parse(value);
    throw FormatException('Cannot parse numeric value: $value');
  }

  /// Parses a TimeOfDay from dynamic input.
  /// Supports TimeOfDay, "HH:mm" strings, and maps with 'hour' and 'minute' keys.
  TimeOfDay _parseTime(dynamic value) {
    if (value is TimeOfDay) return value;

    if (value is String) {
      // Parse "HH:mm" format
      final parts = value.split(':');
      if (parts.length == 2) {
        return TimeOfDay(
          hour: int.parse(parts[0]),
          minute: int.parse(parts[1]),
        );
      }
    }

    if (value is Map &&
        value.containsKey('hour') &&
        value.containsKey('minute')) {
      return TimeOfDay(hour: value['hour'], minute: value['minute']);
    }

    throw FormatException('Cannot parse time value: $value');
  }

  int _compareTime(TimeOfDay a, TimeOfDay b) {
    if (a.hour != b.hour) return a.hour.compareTo(b.hour);
    return a.minute.compareTo(b.minute);
  }
}
