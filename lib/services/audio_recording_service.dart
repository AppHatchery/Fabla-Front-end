import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';

import 'package:audio_diaries_flutter/core/utils/formatter.dart'
    show formatDate;
import 'package:audio_diaries_flutter/core/utils/statuses.dart';
import 'package:audio_diaries_flutter/services/audio_segment_merger.dart';
import 'package:audio_diaries_flutter/services/crashlytics_service.dart';
import 'package:audio_diaries_flutter/services/recording_audio_session.dart';
import 'package:audio_diaries_flutter/services/recording_foreground_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

@immutable
class AudioRecordingState {
  const AudioRecordingState({
    this.status = AudioRecordingStatus.stopped,
    this.elapsed = Duration.zero,
    this.isInterrupted = false,
    this.hasTake = false,
    this.takeWasEmpty = false,
    this.joinFailed = false,
    this.microphoneUnavailable = false,
  });

  final AudioRecordingStatus status;

  final Duration elapsed;

  /// Whether this take is paused because the audio system took the microphone,
  /// rather than because the participant chose to stop talking.
  ///
  /// A fact about the take, not about the interruption: it outlives the
  /// interruption itself and only clears when the participant acts — a resume,
  /// a stop, or a fresh take. Clearing it the moment the audio system said the
  /// interruption was over took the notice down while the take was still
  /// sitting there paused, waiting to be resumed.
  final bool isInterrupted;

  final bool hasTake;

  final bool takeWasEmpty;

  /// Whether the last stop could not join the take's segments into one file.
  /// iOS only, since only an interruption there splits a take: see
  /// [AudioRecordingService].
  ///
  /// Nothing is lost. The take stays paused with every segment on disk, so
  /// the participant can stop again to retry the join, or resume and carry
  /// on. Cleared by a successful stop, a resume, a discard or a fresh take.
  final bool joinFailed;

  /// Whether the last attempt to start a take was refused because the audio
  /// system would not hand over the microphone, most often because a call
  /// still holds it.
  ///
  /// Nothing was recorded, and the participant can try again once the
  /// microphone is free. Kept apart from [takeWasEmpty] because the cause and
  /// the remedy differ: that take ran and captured nothing, this one never
  /// began. Cleared by the next start attempt or a discard.
  final bool microphoneUnavailable;

  bool get isRecording => status == AudioRecordingStatus.recording;

  bool get isPaused => status == AudioRecordingStatus.paused;

  /// Whether a finished take is sitting on disk waiting to be saved or redone.
  /// Based on [hasTake], not [elapsed]. A take can be stopped before the
  /// elapsed counter's first tick, so using the clock left a real file on disk
  /// with no save button and no way to reach it.
  bool get hasCompletedTake =>
      status == AudioRecordingStatus.stopped && hasTake;

  AudioRecordingState copyWith({
    AudioRecordingStatus? status,
    Duration? elapsed,
    bool? isInterrupted,
    bool? hasTake,
    bool? takeWasEmpty,
    bool? joinFailed,
    bool? microphoneUnavailable,
  }) {
    return AudioRecordingState(
      status: status ?? this.status,
      elapsed: elapsed ?? this.elapsed,
      isInterrupted: isInterrupted ?? this.isInterrupted,
      hasTake: hasTake ?? this.hasTake,
      takeWasEmpty: takeWasEmpty ?? this.takeWasEmpty,
      joinFailed: joinFailed ?? this.joinFailed,
      microphoneUnavailable:
          microphoneUnavailable ?? this.microphoneUnavailable,
    );
  }

  // Value equality is what lets ValueNotifier drop a no-op publish, so a
  // handler that re-asserts the state the recorder is already in does not
  // rebuild the UI.
  @override
  bool operator ==(Object other) =>
      other is AudioRecordingState &&
      other.status == status &&
      other.elapsed == elapsed &&
      other.isInterrupted == isInterrupted &&
      other.hasTake == hasTake &&
      other.takeWasEmpty == takeWasEmpty &&
      other.joinFailed == joinFailed &&
      other.microphoneUnavailable == microphoneUnavailable;

  @override
  int get hashCode => Object.hash(status, elapsed, isInterrupted, hasTake,
      takeWasEmpty, joinFailed, microphoneUnavailable);
}

/// The outcome of a save attempt, plus the file it produced.
@immutable
class RecordingSaveResult {
  const RecordingSaveResult(this.outcome, [this.path]);

  final RecordingSaveOutcome outcome;

  /// Absolute path of the captured audio. Non-null only when [outcome] is
  /// [RecordingSaveOutcome.saved].
  final String? path;
}

typedef RecordingAudioSessionFactory = RecordingAudioSession Function({
  required Future<void> Function(CaptureLoss loss) onCaptureCompromised,
});

/// Captures one diary answer from the microphone.
///
/// Owns everything about a take that is not on screen: the recorder, the
/// wakelock, the elapsed timer, and the file. The audio session and the Android
/// microphone service live in their own classes; this one decides how to react
/// to them, because it is the only thing holding the recorder lock.
///
/// Callers use the intents ([record], [stop], [discardTake], [save]) and render
/// whatever [state] publishes. No UI type reaches this class.
///
/// One instance per answer, on purpose. Two recordings must never share a
/// recorder, a file or a timer. Build it when the recording UI opens and
/// [dispose] it when that UI closes; after that the instance is spent.
///
/// On iOS a take can be recorded in several segments. flutter_sound records
/// there through one `AVAudioRecorder`, which iOS stops rather than pauses when
/// an interruption (Siri, a call, an alarm) takes the session, and the plugin
/// never notices. Resuming that recorder calls `record` on a stopped recorder,
/// which erases the file, so everything said before the interruption was
/// lost. Instead the interrupted segment is stopped and kept as a finished
/// file, the take stays paused, and resuming starts a new segment in a new
/// file. [stop] joins the segments into one file through
/// [AudioSegmentMerger]. Android's recorder really does pause, so a take there
/// is always one segment.
///
/// ```dart
/// final service = AudioRecordingService(promptId: 0, limit: limit);
/// await service.initialize();
/// if (await service.ensureMicrophonePermission()) await service.record();
/// ```
class AudioRecordingService {
  AudioRecordingService({
    required this.promptId,
    this.limit,
    this.onLimitReached,
    RecordingForegroundService? foregroundService,
    RecordingAudioSessionFactory? audioSessionFactory,
    AudioSegmentMerger? segmentMerger,
  })  : _foregroundService = foregroundService ?? RecordingForegroundService(),
        _audioSessionFactory = audioSessionFactory ?? RecordingAudioSession.new,
        _segmentMerger = segmentMerger ?? AudioSegmentMerger();

  final int promptId;

  final Duration? limit;

  final VoidCallback? onLimitReached;

  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();

  final RecordingForegroundService _foregroundService;

  final RecordingAudioSessionFactory _audioSessionFactory;

  final AudioSegmentMerger _segmentMerger;

  late final RecordingAudioSession _audioSession = _audioSessionFactory(
    onCaptureCompromised: _respondToCaptureLoss,
  );

  final ValueNotifier<AudioRecordingState> _state =
      ValueNotifier<AudioRecordingState>(const AudioRecordingState());

  /// The current recorder state, and a listenable for changes to it.
  ValueListenable<AudioRecordingState> get state => _state;

  FlutterSoundRecorder get recorder => _recorder;

  Timer? _timer;

  /// When the current stretch of recording began, and the elapsed time at
  /// that moment. Elapsed time is read off the clock from these rather than
  /// counted in ticks, because ticks stall while the app is in the background
  /// and the count then fell behind the Live Activity's timer.
  DateTime? _runStartedAt;
  Duration _elapsedAtRunStart = Duration.zero;

  String? _requestedTakePath;

  String? _takePath;

  /// Where the live take's first segment is recorded, and where [stop] leaves
  /// the joined take. Keeping the name means a take split by an interruption
  /// is saved under the same name as one that was not.
  String? _takeBasePath;

  /// Finished segments of the live take, oldest first. Only ever more than one
  /// on iOS: see the class doc.
  final List<String> _segments = [];

  /// Segments started in the live take, used to name the next one. A counter
  /// rather than `_segments.length`, because an empty segment is dropped and
  /// reusing its number would be confusing to anyone reading the disk.
  int _segmentCount = 0;

  /// Join attempts made for the live take, used to give each one its own
  /// output file. A join that timed out may still be writing its file
  /// natively, so a retry into the same name would race it.
  int _joinAttempts = 0;

  /// Output files of the live take's joins that did not succeed. Deleted once
  /// the take is joined or thrown away, since none of them is the take.
  final List<String> _abandonedJoins = [];

  /// Whether the live take's current segment was stopped by an interruption.
  ///
  /// The take is paused, but flutter_sound's recorder is stopped, not paused.
  /// Resuming has to start a new segment rather than call `resumeRecorder`,
  /// and [record] has to route here on this flag, because to the recorder
  /// nothing is live.
  bool _segmentSealed = false;

  bool _recorderBusy = false;

  /// Whether the session was taken back when the last interruption ended,
  /// so resuming need not activate it again. See
  /// [_reclaimSessionAfterInterruption].
  bool _sessionReclaimed = false;

  bool _disposed = false;

  DateTime? _recordingStartedAt;

  static const _minimumRecordingStartDelay = Duration(milliseconds: 400);

  static const _lockPollInterval = Duration(milliseconds: 25);
  static const _lockWaitTimeout = Duration(seconds: 2);

  @visibleForTesting
  static const encoderFlushGrace = Duration(milliseconds: 200);

  /// Opens the recorder and starts listening for audio-system events.
  ///
  /// Failures are reported and swallowed: a recorder that could not be opened
  /// surfaces later as a failed [record], which is where the participant can
  /// actually be told.
  Future<void> initialize() async {
    try {
      _foregroundService.configure();

      await _recorder.openRecorder();

      await _recorder.setSubscriptionDuration(
        const Duration(milliseconds: 60),
      );

      _audioSession.onInterruptionEnded = _reclaimSessionAfterInterruption;
      await _audioSession.startListening();
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'recorderInit failed',
      );
    }
  }

  Future<bool> ensureMicrophonePermission() async {
    final status = await Permission.microphone.request();
    return status.isGranted;
  }

  Future<void> record() async {
    if (_recorderBusy) return;
    _recorderBusy = true;

    try {
      if (_disposed) return;

      // A take waiting to be saved is never recorded over. Redo discards it
      // first; anything else reaching here is a stale tap, and starting a
      // take would write a new file and orphan this one.
      if (_state.value.hasCompletedTake) return;

      if (_recorder.isRecording) {
        await _pauseCapture(failureReason: 'pauseRecorder failed');
      } else if (_recorder.isPaused || _segmentSealed) {
        await _resumeTake();
      } else {
        await _startTake();
      }
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'record() failed',
      );
    } finally {
      _recorderBusy = false;
    }
  }

  Future<void> _startTake() async {
    _requestedTakePath = null;

    try {
      final path = await _filePath();

      // Before anything is claimed, so a refusal has nothing to undo. On iOS
      // flutter_sound reports a start as successful whether or not the session
      // is active, so going ahead would show "Recording" over silence. Most
      // likely straight after an interruption, while the call that caused it
      // still holds the session.
      CrashlyticsService().log('Activating audio session: start of take');

      if (!await _audioSession.activate()) {
        _emit(
          status: AudioRecordingStatus.stopped,
          elapsed: Duration.zero,
          isInterrupted: false,
          hasTake: false,
          takeWasEmpty: false,
          joinFailed: false,
          microphoneUnavailable: true,
        );
        return;
      }

      _setWakelock(enable: true);

      await _audioSession.captureInputDevices();
      await _foregroundService.start();
      await _recorder.startRecorder(codec: Codec.aacMP4, toFile: path);
      _requestedTakePath = path;
      _takeBasePath = path;
      _segments.clear();
      _segmentCount = 1;
      _joinAttempts = 0;
      _abandonedJoins.clear();
      _segmentSealed = false;
      _recordingStartedAt = DateTime.now();

      _emit(
        status: AudioRecordingStatus.recording,
        elapsed: Duration.zero,
        isInterrupted: false,
        hasTake: false,
        takeWasEmpty: false,
        joinFailed: false,
        microphoneUnavailable: false,
      );

      _startTimer();

      await Future<void>.delayed(_minimumRecordingStartDelay);
    } catch (e, s) {
      debugPrint('record() failed: $e');

      CrashlyticsService().recordError(
        e,
        s,
        reason: 'record() failed',
      );

      _setWakelock(enable: false);
      await _foregroundService.stop();
      await _audioSession.deactivate();

      _emit(
        status: AudioRecordingStatus.stopped,
        elapsed: Duration.zero,
        isInterrupted: false,
        hasTake: false,
        takeWasEmpty: false,
        joinFailed: false,
        microphoneUnavailable: false,
      );
    }
  }

  Future<void> _pauseCapture({
    required String failureReason,
    bool? interrupted,
  }) async {
    _setWakelock(enable: false);

    _stopTimer();

    try {
      await _recorder.pauseRecorder();
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: failureReason,
      );
    }

    await _foregroundService.stop();

    _emit(
      status: AudioRecordingStatus.paused,
      isInterrupted: interrupted,
    );
  }

  Future<void> _resumeTake() async {
    // An interrupted take reclaims the session here, or already did when the
    // interruption ended (see [_reclaimSessionAfterInterruption]), since iOS
    // refuses a background app the session any later. Either way the route
    // is re-snapshotted here, against what is plugged in as capture starts
    // again, not at the moment Siri finished.
    //
    // Before anything is claimed. If the session will not come back, a call
    // still holding it, the take stays paused: resuming anyway would record
    // silence under "Recording". A sealed segment always reclaims, because
    // the interruption that sealed it took the session.
    final reclaimed = _sessionReclaimed;
    _sessionReclaimed = false;

    if (_state.value.isInterrupted || _segmentSealed) {
      if (!reclaimed) {
        CrashlyticsService().log(
          'Activating audio session: resume of take, '
          'interrupted=${_state.value.isInterrupted}, '
          'segmentSealed=$_segmentSealed',
        );

        // reclaim, not activate: on Android it first drops the stale focus
        // request a call left behind; on iOS it is activate.
        if (!await _audioSession.reclaim()) {
          _emit(microphoneUnavailable: true);
          return;
        }
      }
      await _audioSession.captureInputDevices();
    }

    if (_segmentSealed) {
      await _startNextSegment();
      return;
    }

    _setWakelock(enable: true);

    await _foregroundService.start();

    try {
      await _recorder.resumeRecorder();
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'resumeRecorder failed',
      );

      _setWakelock(enable: false);
      await _foregroundService.stop();

      _emit(status: AudioRecordingStatus.paused);
      return;
    }

    _emit(
      status: AudioRecordingStatus.recording,
      isInterrupted: false,
      microphoneUnavailable: false,
    );

    _startTimer();
  }

  /// Resumes a take whose last segment an interruption stopped, by recording
  /// the next segment into a file of its own.
  ///
  /// If the recorder will not start, the take stays paused with its finished
  /// segments untouched, so another tap can try again.
  Future<void> _startNextSegment() async {
    final path = _segmentPath(_segmentCount + 1);

    _setWakelock(enable: true);

    await _foregroundService.start();

    try {
      await _recorder.startRecorder(codec: Codec.aacMP4, toFile: path);
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'Starting the next segment failed',
      );

      _setWakelock(enable: false);
      await _foregroundService.stop();

      // Nothing was kept from it, so nothing it opened is worth keeping.
      await _deleteFile(path);
      return;
    }

    _segmentCount++;
    _requestedTakePath = path;
    _segmentSealed = false;

    _emit(
      status: AudioRecordingStatus.recording,
      isInterrupted: false,
      joinFailed: false,
      microphoneUnavailable: false,
    );

    _startTimer();
  }

  Future<bool> stop() async {
    if (_disposed || _recorderBusy) return false;
    _recorderBusy = true;

    try {
      return await _finishTake();
    } finally {
      _recorderBusy = false;
    }
  }

  /// Ends the live take, recording or paused, and reports whether there is one
  /// to save. The caller holds the recorder lock.
  ///
  /// A take in several segments is joined here, not in [save], so what
  /// [AudioRecordingState.hasTake] puts on screen is always one file.
  Future<bool> _finishTake() async {
    final startedAt = _recordingStartedAt;
    if (startedAt == null) return false;

    _stopTimer();
    _recordingStartedAt = null;

    _setWakelock(enable: false);
    await _foregroundService.stop();

    // A sealed segment was already stopped and kept by the interruption.
    if (!_segmentSealed) {
      String? reported;
      try {
        reported = await _recorder.stopRecorder();
      } catch (e, s) {
        CrashlyticsService().recordError(
          e,
          s,
          reason: 'stopRecorder failed',
        );

        // flutter_sound reports a failed stop by throwing after it has
        // already marked the recorder stopped. Publishing paused then sent the
        // next tap to a fresh take, which wrote a new file and orphaned this
        // one. So only a recorder that really is still live is left to be
        // stopped again; a stopped one goes on to have its file checked like
        // any other stop.
        if (!_recorder.isStopped) {
          _recordingStartedAt = startedAt;

          _emit(status: AudioRecordingStatus.paused);

          return false;
        }
      }

      await _keepSegment(reported);
    }

    _segmentSealed = false;

    if (_segments.isEmpty) {
      _takePath = null;

      _emit(
        status: AudioRecordingStatus.stopped,
        elapsed: Duration.zero,
        isInterrupted: false,
        hasTake: false,
        takeWasEmpty: true,
        joinFailed: false,
      );

      return false;
    }

    final outcome = await _joinSegments();

    if (outcome is SegmentsUnusable) {
      // No segment could be read, so another attempt would fail the same way
      // and stop would look dead. The take ends as an empty one instead. Its
      // files are unreadable, so deleting them loses nothing.
      await _deleteFiles(_releaseSegments());
      await _deleteFiles(_releaseAbandonedJoins());
      _requestedTakePath = null;
      _takePath = null;

      _emit(
        status: AudioRecordingStatus.stopped,
        elapsed: Duration.zero,
        isInterrupted: false,
        hasTake: false,
        takeWasEmpty: true,
        joinFailed: false,
      );

      return false;
    }

    if (outcome is! SegmentsJoined) {
      // Every segment is still on disk. Leaving the take paused and sealed
      // means the next stop tries the join again, and a resume carries on
      // recording, rather than any of it being thrown away.
      _recordingStartedAt = startedAt;
      _segmentSealed = true;

      _emit(
        status: AudioRecordingStatus.paused,
        isInterrupted: false,
        joinFailed: true,
      );

      return false;
    }

    _segments.clear();
    _takePath = outcome.path;

    // Joins that failed or timed out before this one are not the take.
    await _deleteFiles(_releaseAbandonedJoins());

    _emit(
      status: AudioRecordingStatus.stopped,
      isInterrupted: false,
      hasTake: true,
      joinFailed: false,
    );

    return true;
  }

  /// Stops the segment being recorded when an interruption takes the session,
  /// keeping what it captured and leaving the take paused to be resumed.
  /// iOS only: see the class doc. The caller holds the recorder lock.
  ///
  /// A take the participant had already paused is sealed too, since iOS stops
  /// that recorder just the same and resuming it is what erases the file.
  Future<void> _sealSegment() async {
    if (_recordingStartedAt == null || _segmentSealed) return;

    _stopTimer();

    _setWakelock(enable: false);
    await _foregroundService.stop();

    String? reported;
    try {
      reported = await _recorder.stopRecorder();
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'stopRecorder on interruption failed',
      );

      // Same as in [_finishTake]: a recorder still live after a failed stop
      // is left for the next stop to try again, and nothing is sealed.
      if (!_recorder.isStopped) {
        _emit(status: AudioRecordingStatus.paused, isInterrupted: true);
        return;
      }
    }

    await _keepSegment(reported);

    _segmentSealed = true;

    _emit(status: AudioRecordingStatus.paused, isInterrupted: true);
  }

  /// Adds the segment the recorder just stopped to the take, or clears away
  /// what it left if there is nothing in it.
  Future<void> _keepSegment(String? reported) async {
    final path = await _locateTake(reported);

    if (path != null) {
      _segments.add(path);
    } else {
      CrashlyticsService().recordError(
        StateError('stopRecorder produced no usable file'),
        StackTrace.current,
        reason: 'stopRecorder produced no file',
        context: {
          'prompt_id': promptId,
          'reported_path': reported ?? 'null',
          'segment': _segmentCount,
        },
      );

      await _deleteCandidates(reported);

      _requestedTakePath = null;
    }

    // Left set when the segment is kept. If the recorder reported the audio
    // somewhere else, the requested file is an empty placeholder, and
    // [discardTake] can only delete it while this still names it.
  }

  /// Joins the take's segments into the file at [_takeBasePath] and reports
  /// where the take ended up, or why it could not be joined.
  ///
  /// A take that was never split, the usual case and every Android take, is
  /// left exactly where the recorder put it, even when that is not the path it
  /// was asked for. Only a split take is moved to the base name, which also
  /// covers one whose empty first segment was dropped.
  Future<SegmentMergeResult> _joinSegments() async {
    final base = _takeBasePath ?? _segments.first;

    final String joined;
    if (_segments.length == 1) {
      joined = _segments.single;
    } else {
      final output = _joiningPath(base, ++_joinAttempts);
      final result = await _segmentMerger.merge(
        List.of(_segments),
        output: output,
      );

      if (result is! SegmentsJoined) {
        _abandonedJoins.add(output);
        return result;
      }

      joined = result.path;
    }

    if (joined == base || _segmentCount <= 1) return SegmentsJoined(joined);

    try {
      // Replaces the first segment, which the joined file now contains.
      await File(joined).rename(base);
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'Moving the joined take into place failed',
      );

      // The joined file still holds the whole take, just under another name,
      // so it is kept as it is and nothing else is touched.
      return SegmentsJoined(joined);
    }

    // A copy, because the list must not change under a loop that awaits.
    for (final segment in List.of(_segments)) {
      if (segment != base) await _deleteFile(segment);
    }

    return SegmentsJoined(base);
  }

  /// The file the [n]th segment of the live take is recorded into. The first
  /// is the base path itself.
  String _segmentPath(int n) {
    final base = _takeBasePath!;
    if (n <= 1) return base;

    return '${p.withoutExtension(base)}_part$n${p.extension(base)}';
  }

  /// The file the [attempt]th join of the live take writes into.
  String _joiningPath(String base, int attempt) =>
      '${p.withoutExtension(base)}_joined$attempt${p.extension(base)}';

  /// Empties the take's segment list and returns what it held, so a caller
  /// can await over the files without the list changing under it.
  List<String> _releaseSegments() {
    final segments = List.of(_segments);
    _segments.clear();
    return segments;
  }

  /// Empties [_abandonedJoins] and returns what it held, like
  /// [_releaseSegments].
  List<String> _releaseAbandonedJoins() {
    final joins = List.of(_abandonedJoins);
    _abandonedJoins.clear();
    return joins;
  }

  Future<void> _deleteFiles(List<String> paths) async {
    for (final path in paths) {
      await _deleteFile(path);
    }
  }

  /// Finds the file a finished take is actually in, or `null` if there is not
  /// one.
  ///
  /// [reported] is whatever `stopRecorder()` returned, which is often not a
  /// path: flutter_sound gives `null` on a failed stop and the literal string
  /// `'Recorder is not open'` in some states. So the path we asked it to write
  /// is tried first, and neither name counts until the file has bytes in it.
  ///
  /// Checked here as well as in [save] because [AudioRecordingState.hasTake]
  /// puts the save button on screen, and a take with no file must never reach
  /// it.
  Future<String?> _locateTake(String? reported) async {
    final candidates = _takeCandidates(reported);

    if (candidates.isEmpty) return null;

    for (final candidate in candidates) {
      if (await _isNonEmptyFile(candidate)) return candidate;
    }

    await Future<void>.delayed(encoderFlushGrace);

    for (final candidate in candidates) {
      if (await _isNonEmptyFile(candidate)) return candidate;
    }

    return null;
  }

  /// The files a finished take could be in: the one we asked the recorder to
  /// write, plus [other] — the stop's reported path when a segment ends, the
  /// located take in [discardTake].
  ///
  /// A set, so the usual case of both naming the same file is handled once.
  /// Neither name is reliably a path, so callers must check the file itself.
  Set<String> _takeCandidates(String? other) {
    final requested = _requestedTakePath;

    return {
      if (requested != null) requested,
      if (other != null) other,
    };
  }

  /// Deletes every file the finished take could be in.
  ///
  /// Both names, not one. When they differ, the other is an empty placeholder
  /// the encoder opened and never wrote to. Safe because every caller has
  /// already decided there is nothing worth keeping, and a name that is not a
  /// real path is a no-op.
  Future<void> _deleteCandidates(String? other) async {
    for (final candidate in _takeCandidates(other)) {
      await _deleteFile(candidate);
    }
  }

  /// Throws away the take just captured, so a fresh [record] starts clean.
  ///
  /// The file is deleted rather than orphaned because the participant has
  /// explicitly rejected it. The path reference is cleared either way, so a
  /// later [save] cannot persist a path that no longer exists.
  Future<void> discardTake() async {
    _stopTimer();

    _emit(
      elapsed: Duration.zero,
      hasTake: false,
      takeWasEmpty: false,
      joinFailed: false,
      microphoneUnavailable: false,
    );

    // The participant has explicitly rejected this take, so nothing it left
    // behind is worth keeping. Segments too: a take whose join failed still
    // has them on disk.
    await _deleteCandidates(_takePath);
    await _deleteFiles(_releaseSegments());
    await _deleteFiles(_releaseAbandonedJoins());

    _requestedTakePath = null;
    _takePath = null;
  }

  Future<RecordingSaveResult> save() async {
    try {
      _setWakelock(enable: false);
      _stopTimer();

      await _foregroundService.stop();

      _emit(status: AudioRecordingStatus.stopped);

      final path = _takePath;
      if (path == null) {
        return const RecordingSaveResult(RecordingSaveOutcome.nothingRecorded);
      }

      if (!await _isNonEmptyFile(path)) {
        _takePath = null;

        await CrashlyticsService().recordError(
          FileSystemException(
            'Recorder produced no audio file',
            path,
          ),
          StackTrace.current,
          reason: 'save() aborted - empty recording',
          context: {
            'prompt_id': promptId,
          },
        );

        _emit(
          elapsed: Duration.zero,
          hasTake: false,
          takeWasEmpty: true,
        );

        return const RecordingSaveResult(RecordingSaveOutcome.emptyFile);
      }

      return RecordingSaveResult(RecordingSaveOutcome.saved, path);
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'save() failed',
      );

      return const RecordingSaveResult(RecordingSaveOutcome.failed);
    }
  }

  /// Pauses a live recording when the app goes to the background and the
  /// foreground service is not there to protect it.
  ///
  /// The fallback for a device where the service could not start. Android then
  /// hands the recorder silence, so pausing is the honest outcome: nothing is
  /// lost and the take can be resumed.
  ///
  /// iOS keeps recording. It declares the `audio` background mode, so capture
  /// really does continue, and pausing would interrupt a take for a glance at
  /// a notification.
  Future<void> handleAppBackgrounded() async {
    if (!Platform.isAndroid) return;

    if (!await _acquireRecorderLock()) return;

    try {
      // Checked once the lock is held, not before: a take still starting reads
      // as not recording, and skipping it then left it capturing silence.
      if (_foregroundService.isActive || !_recorder.isRecording) return;

      await _pauseCapture(
        failureReason: 'pauseRecorder on app background failed',
      );
    } finally {
      _recorderBusy = false;
    }
  }

  /// Reclaims the audio session when the app comes back to the foreground.
  ///
  /// Only for a session this service was actually using. Reactivating every
  /// time would grab exclusive audio focus on every return, so just having the
  /// recording sheet open would stop the participant's music.
  Future<void> handleAppResumed() async {
    if (_disposed) return;
    if (!_recorder.isRecording && !_recorder.isPaused) return;

    CrashlyticsService().log(
      'Activating audio session: app resumed, '
      'recording=${_recorder.isRecording}, paused=${_recorder.isPaused}',
    );

    await _audioSession.activate();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;

    _timer?.cancel();
    _runStartedAt = null;
    _audioSession.stopListening();

    // Let an in-flight move finish before teardown touches the audio stack.
    // `_disposed` is already set, so nothing new can claim the recorder. Tearing
    // down on top of a live startRecorder() leaves the file truncated and the
    // native recorder locked. Bounded, so a stuck move cannot block dispose.
    if (!await _waitForRecorderIdle()) {
      CrashlyticsService().recordError(
        StateError('Recorder still busy at dispose'),
        StackTrace.current,
        reason: 'Dispose timed out waiting for the recorder',
      );
    }

    _setWakelock(enable: false);
    await _foregroundService.stop();
    await _audioSession.deactivate();
    await _shutdownRecorder();

    _state.dispose();
  }

  void _emit({
    AudioRecordingStatus? status,
    Duration? elapsed,
    bool? isInterrupted,
    bool? hasTake,
    bool? takeWasEmpty,
    bool? joinFailed,
    bool? microphoneUnavailable,
  }) {
    if (_disposed) return;

    _state.value = _state.value.copyWith(
      status: status,
      elapsed: elapsed,
      isInterrupted: isInterrupted,
      hasTake: hasTake,
      takeWasEmpty: takeWasEmpty,
      joinFailed: joinFailed,
      microphoneUnavailable: microphoneUnavailable,
    );
  }

  /// Holds the screen awake while a take is being captured, and releases it
  /// everywhere capture ends.
  ///
  /// Not awaited on purpose — the caller has nothing to do with the answer —
  /// but the failure is still caught. An unhandled one would be logged as a
  /// *fatal*, so a wakelock hiccup would look like a crash in Crashlytics.
  void _setWakelock({required bool enable}) =>
      unawaited(_toggleWakelock(enable: enable));

  Future<void> _toggleWakelock({required bool enable}) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'Wakelock toggle failed',
      );
    }
  }

  void _startTimer() {
    if (_disposed) return;
    _timer?.cancel();
    _elapsedAtRunStart = _state.value.elapsed;
    _runStartedAt = DateTime.now();

    final effectiveLimit =
        (limit != null && limit!.inSeconds > 0) ? limit! : null;

    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (effectiveLimit != null && _runningElapsed >= effectiveLimit) {
        final stopped = await stop();

        if (stopped && !_disposed) {
          onLimitReached?.call();
        }

        return;
      }

      _emit(elapsed: _runningElapsed);
    });
  }

  /// Elapsed time of the take right now, in whole seconds like the display.
  Duration get _runningElapsed {
    final startedAt = _runStartedAt;
    if (startedAt == null) return _state.value.elapsed;
    final elapsed = _elapsedAtRunStart + DateTime.now().difference(startedAt);
    return Duration(seconds: elapsed.inSeconds);
  }

  /// Stops the elapsed timer, keeping the time recorded up to this moment so
  /// a pause shows the same time everywhere.
  void _stopTimer() {
    _timer?.cancel();
    if (_runStartedAt == null) return;
    final elapsed = _runningElapsed;
    _runStartedAt = null;
    _emit(elapsed: elapsed);
  }

  /// Ends any live take before closing the recorder.
  ///
  /// Teardown is not always a button press — a back gesture, a popped route —
  /// so it can land on a running encoder. Closing one outright leaves the file
  /// truncated and locked; stopping first flushes it to disk. Different from
  /// the wait in [dispose], which lets an in-flight *move* finish.
  ///
  /// The take is not saved, because nothing here has the participant's consent
  /// to keep it, so its file, or its segments, are left on disk unreferenced.
  /// No cleanup pass for those orphans exists yet.
  Future<void> _shutdownRecorder() async {
    try {
      if (_recorder.isRecording || _recorder.isPaused) {
        await _recorder.stopRecorder();
      }
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'stopRecorder during dispose failed',
      );
    }

    try {
      await _recorder.closeRecorder();
    } catch (e, s) {
      CrashlyticsService().recordError(
        e,
        s,
        reason: 'closeRecorder during dispose failed',
      );
    }
  }

  /// Waits for any in-flight transition to finish, then takes the recorder
  /// lock. Reports false only if the service was disposed while waiting.
  ///
  /// The two kinds of caller differ. [record] and [stop] are taps, and a tap
  /// that lands mid-move is best ignored — the participant can tap again. The
  /// audio-system handlers have nobody to tap again, and dropping their pause
  /// leaves the recorder writing silence, so they queue instead.
  ///
  /// No deadline. Giving up used to publish a pause that never happened, with
  /// the recorder still running under it; every holder releases in `finally`,
  /// and [dispose] ends the wait.
  ///
  /// Polling, not a queue. Several handlers can wait at once (an unplugged
  /// headset reports both "becoming noisy" and a device change), and each
  /// re-reads the recorder once it holds the lock, so the order they win in
  /// does not matter. The claim must happen in the same synchronous step as
  /// the check: split across an `await`, two waiters could both come out
  /// holding it.
  Future<bool> _acquireRecorderLock() async {
    while (!_disposed) {
      if (!_recorderBusy) {
        _recorderBusy = true;
        return true;
      }

      await Future<void>.delayed(_lockPollInterval);
    }

    return false;
  }

  /// Waits out an in-flight transition without claiming the recorder. Reports
  /// whether it came free.
  ///
  /// Only [dispose] wants this: it has nothing to claim the lock for, and
  /// unlike a handler waiting its turn it cannot abandon the wait once
  /// `_disposed` is set — it *is* the teardown.
  Future<bool> _waitForRecorderIdle() async {
    final deadline = DateTime.now().add(_lockWaitTimeout);

    while (_recorderBusy) {
      if (DateTime.now().isAfter(deadline)) return false;

      await Future<void>.delayed(_lockPollInterval);
    }

    return true;
  }

  /// Whether an audio interruption stops the current segment rather than
  /// pausing the recorder. See the class doc for why iOS differs. Read off
  /// [defaultTargetPlatform] so a test can override it.
  bool get _interruptionSealsSegment =>
      defaultTargetPlatform == TargetPlatform.iOS;

  /// Responds to the audio system taking the route or the focus away from a
  /// take. Driven by [RecordingAudioSession].
  ///
  /// Nothing is checked before the lock is held. A take still starting or
  /// resuming reads as not recording, and bailing out then dropped the
  /// interruption: the take carried on as if nothing had happened.
  /// Takes the session back as soon as an interruption ends, for a take it
  /// paused.
  ///
  /// iOS only hands the session back to a background app at this moment. The
  /// take stays paused and keeps its interrupted notice: this only makes sure
  /// a resume from the Live Activity, with Fabla still in the background, has
  /// a session to record into. Without it that resume hit '!int' and did
  /// nothing.
  Future<void> _reclaimSessionAfterInterruption() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    if (!await _acquireRecorderLock()) return;

    try {
      if (!_state.value.isInterrupted) return;

      CrashlyticsService().log(
        'Activating audio session: interruption ended, '
        'segmentSealed=$_segmentSealed',
      );
      _sessionReclaimed = await _audioSession.activate();
    } finally {
      _recorderBusy = false;
    }
  }

  Future<void> _respondToCaptureLoss(CaptureLoss loss) async {
    if (!await _acquireRecorderLock()) return;
    _sessionReclaimed = false;

    try {
      if (loss == CaptureLoss.interruption && _interruptionSealsSegment) {
        // Does nothing when no take is live, or when the segment is already
        // sealed.
        await _sealSegment();
        return;
      }

      if (!_recorder.isRecording) return;

      await _pauseCapture(
        failureReason: 'Failed to pause recorder for audio issue',
        interrupted: true,
      );
    } finally {
      _recorderBusy = false;
    }
  }

  Future<String> _filePath() async {
    final directory = await getApplicationDocumentsDirectory();
    final dir = await Directory(p.join(directory.path, 'audios'))
        .create(recursive: true);
    final now = DateTime.now();
    final fileName = 'audio_prompt_${promptId + 1}_${formatDate(now)}.m4a';
    return p.join(dir.path, fileName);
  }

  /// Whether [path] is a file with bytes in it, as of right now.
  ///
  /// Existence is re-checked on every call, not just length: a stale path that
  /// a redo already deleted must not be resurrected by a retry.
  Future<bool> _isNonEmptyFile(String path) async {
    final file = File(path);

    if (!await file.exists()) return false;

    return await file.length() > 0;
  }

  /// Deletes a take's file if it is still there.
  ///
  /// Failure is logged rather than thrown: a file left behind is untidy, and
  /// nothing the participant does next depends on the disk being clean.
  Future<void> _deleteFile(String? path) async {
    if (path == null) return;

    final file = File(path);

    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      dev.log('Error deleting file: $e');
    }
  }
}
