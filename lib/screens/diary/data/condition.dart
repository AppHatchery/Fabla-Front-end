import 'dart:developer' as dev;

import 'package:audio_diaries_flutter/core/utils/formatter.dart'
    show parseConditionType, conditionTypeToString;
import 'package:audio_diaries_flutter/core/utils/types.dart';

class PromptCondition {
  int id;
  int targetPrompt; // Prompt's question number
  ConditionType conditionType;
  dynamic expectedValue; // The expected value to meet the condition

  PromptCondition({
    this.id = 0,
    required this.targetPrompt,
    required this.conditionType,
    this.expectedValue,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'target_question_number': targetPrompt,
      'condition_type': conditionTypeToString(conditionType),
      'expected_value': expectedValue,
    };
  }

  /// Reads a condition from protocol JSON, or returns null when it has no
  /// usable target question or condition type. A bad condition is dropped
  /// (and logged) rather than failing the whole protocol.
  static PromptCondition? tryParse(dynamic json) {
    if (json is! Map) {
      dev.log('Dropping condition that is not an object: $json',
          name: 'PromptCondition');
      return null;
    }
    final target = int.tryParse('${json['target_question_number']}');
    final type = json['condition_type'];
    if (target == null || type is! String) {
      dev.log('Dropping condition without a target or type: $json',
          name: 'PromptCondition');
      return null;
    }
    return PromptCondition(
      id: json['id'] is int ? json['id'] : 0,
      targetPrompt: target,
      conditionType: parseConditionType(type),
      expectedValue: json['expected_value'],
    );
  }

  factory PromptCondition.fromJson(Map<String, dynamic> json) {
    return PromptCondition(
      id: json['id'] ?? 0,
      targetPrompt: json['target_question_number'],
      conditionType: parseConditionType(json['condition_type']),
      expectedValue: json['expected_value'],
    );
  }
}
