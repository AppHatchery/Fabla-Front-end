part of 'dynamic_cubit.dart';

sealed class DynamicState extends Equatable {
  const DynamicState();

  @override
  List<Object> get props => [];
}

final class DynamicInitial extends DynamicState {}

final class DynamicLoading extends DynamicState {}

final class DynamicLoaded extends DynamicState {
  final List<Questions> questions;
  const DynamicLoaded({required this.questions});

  @override
  List<Object> get props => [questions];
}

final class DynamicNone extends DynamicState {}

/// UI-agnostic error reason; the presentation layer maps it to localized text.
enum DynamicErrorType { noInternet, uploadFailed }

final class DynamicError extends DynamicState {
  final int questionsLength;
  final DynamicErrorType type;
  const DynamicError(this.type, this.questionsLength);

  @override
  List<Object> get props => [type, questionsLength];
}

final class DynamicUploading extends DynamicState {}

final class DynamicUploaded extends DynamicState {
  final int questionsLength;
  const DynamicUploaded(this.questionsLength);

  @override
  List<Object> get props => [questionsLength];
}
