import UIKit
import Flutter
import Pendo
import FirebaseCore
import FirebaseMessaging
import UserNotifications
import alarm
import flutter_foreground_task
import ActivityKit
import AppIntents
import AVFoundation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {

  @available(iOS 16.2, *)
  private static var currentTimerActivity: Activity<DiaryTimerActivityAttributes>?

  @available(iOS 17.0, *)
  private static var currentDiaryActivity: Activity<DiaryProgressActivityAttributes>?

  // The open diary, kept while its activity steps aside for a recording or
  // timer (only one Live Activity shows at a time; those two outrank it).
  @available(iOS 17.0, *)
  private static var diaryAttributes: DiaryProgressActivityAttributes?
  @available(iOS 17.0, *)
  private static var diaryState: DiaryProgressActivityAttributes.ContentState?

  // The recording's "Saved" card, up for 10 seconds after its activity is
  // otherwise done.
  private static var savedCardShowing = false

  @available(iOS 17.0, *)
  private static var currentRecordingActivity: Activity<DiaryRecordingActivityAttributes>?

  private var liveActivityChannel: FlutterMethodChannel?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    FirebaseApp.configure()

    UNUserNotificationCenter.current().delegate = self
    application.registerForRemoteNotifications()
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }
    SwiftAlarmPlugin.registerBackgroundTasks()
    SwiftFlutterForegroundTaskPlugin.setPluginRegistrantCallback { registry in
                GeneratedPluginRegistrant.register(with: registry)
                }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let liveActivityChannel = FlutterMethodChannel(
      name: "diary/live_activity",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    liveActivityChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleLiveActivityCall(call, result: result)
    }
    self.liveActivityChannel = liveActivityChannel

    // The recording Live Activity's button runs ToggleRecordingPauseIntent in
    // this process; hand it to Dart, which owns the recorder, and wait for it
    // so the activity redraws with the new state rather than the old one.
    if #available(iOS 18.0, *) {
      RecordingIntentBridge.togglePause = { [weak self] intent in
        let needsForeground = await self?.toggleRecordingPause() ?? false
        guard needsForeground else { return }
        // A call took the audio session and iOS won't hand it back to a
        // background app. Ask to open Fabla, then resume from there.
        throw intent.needsToContinueInForegroundError("Open Fabla to resume your recording.") {
          _ = await self?.toggleRecordingPause()
        }
      }
      RecordingIntentBridge.save = { [weak self] in
        await self?.invokeRecording("recordingSave")
      }
      RecordingIntentBridge.toggleTimer = { [weak self] in
        await self?.invokeRecording("timerTogglePause")
      }
    }

    // Joins the segments of a recording split by an interruption. See
    // AudioRecordingService and AudioSegmentMerger on the Dart side.
    let audioSegmentsChannel = FlutterMethodChannel(
      name: "diary/audio_segments",
      binaryMessenger: engineBridge.applicationRegistrar.messenger())
    audioSegmentsChannel.setMethodCallHandler { call, result in
      guard call.method == "merge" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let segments = args["segments"] as? [String],
            let output = args["output"] as? String else {
        result(FlutterError(code: "BAD_ARGS", message: "segments and output required", details: nil))
        return
      }
      Task {
        let reply = await AudioSegmentMerger.merge(segments, into: output)
        await MainActor.run { result(reply) }
      }
    }
  }

  /// Runs the Live Activity's pause/resume in Dart, answering whether it
  /// needs the app in the foreground to finish.
  private func toggleRecordingPause() async -> Bool {
    await withCheckedContinuation { continuation in
      DispatchQueue.main.async {
        guard let channel = self.liveActivityChannel else {
          continuation.resume(returning: false)
          return
        }
        channel.invokeMethod("recordingTogglePause", arguments: nil) { reply in
          let needsForeground = (reply as? [String: Any])?["needsForeground"] as? Bool ?? false
          continuation.resume(returning: needsForeground)
        }
      }
    }
  }

  /// Runs a Live Activity button's action in Dart and waits for it.
  private func invokeRecording(_ method: String) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      DispatchQueue.main.async {
        guard let channel = self.liveActivityChannel else { return continuation.resume() }
        channel.invokeMethod(method, arguments: nil) { _ in continuation.resume() }
      }
    }
  }

  private func handleLiveActivityCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Answered before the guard below, which turns every other call away
    // on older iOS, so Settings can hide the option there.
    if call.method == "isLiveActivitySupported" {
      if #available(iOS 16.2, *) { result(true) } else { result(false) }
      return
    }

    guard #available(iOS 16.2, *) else {
      result(FlutterError(code: "UNAVAILABLE", message: "Live Activities require iOS 16.2+", details: nil))
      return
    }

    let args = call.arguments as? [String: Any]

    switch call.method {
    case "checkLiveActivityPermission":
      // False when the user turned Live Activities off for the app (or in
      // Settings > Face ID & Passcode / Focus restrictions).
      result(ActivityAuthorizationInfo().areActivitiesEnabled)

    case "start":
      guard let endDateMillis = args?["endDateMillis"] as? Double else {
        result(FlutterError(code: "BAD_ARGS", message: "endDateMillis required", details: nil))
        return
      }
      let endDate = Date(timeIntervalSince1970: endDateMillis / 1000)
      let totalDurationMillis = args?["totalDurationMillis"] as? Double
      let totalDuration = totalDurationMillis.map { $0 / 1000 } ?? endDate.timeIntervalSinceNow
      let attributes = DiaryTimerActivityAttributes(
        title: "Meditation timer",
        totalDuration: totalDuration,
        questionNumber: args?["questionNumber"] as? Int,
        questionCount: args?["questionCount"] as? Int,
        canPause: args?["canPause"] as? Bool ?? false)
      let state = DiaryTimerActivityAttributes.ContentState(endDate: endDate, pausedRemaining: nil)
      Task {
        if let existing = AppDelegate.currentTimerActivity {
          await existing.end(nil, dismissalPolicy: .immediate)
        }
        do {
          // staleDate == endDate: the system flips the Live Activity to its
          // "complete" appearance (ActivityViewContext.isStale) exactly when
          // the countdown reaches zero, with no app process required — it
          // stays on screen showing completion even if the app is backgrounded.
          AppDelegate.currentTimerActivity = try Activity.request(
            attributes: attributes,
            content: .init(state: state, staleDate: endDate))
          if #available(iOS 17.0, *) { await AppDelegate.hideDiary() }
          result(nil)
        } catch {
          result(FlutterError(code: "START_FAILED", message: error.localizedDescription, details: nil))
        }
      }

    case "update":
      let endDateMillis = args?["endDateMillis"] as? Double
      let isPaused = args?["isPaused"] as? Bool ?? false
      let pausedRemainingMillis = args?["pausedRemainingMillis"] as? Double
      let endDate = endDateMillis.map { Date(timeIntervalSince1970: $0 / 1000) }
      let state = DiaryTimerActivityAttributes.ContentState(
        endDate: endDate,
        pausedRemaining: isPaused ? (pausedRemainingMillis.map { $0 / 1000 }) : nil)
      Task {
        // No stale date while paused — nothing is counting down.
        await AppDelegate.currentTimerActivity?.update(.init(state: state, staleDate: isPaused ? nil : endDate))
        result(nil)
      }

    case "end":
      Task {
        await AppDelegate.currentTimerActivity?.end(nil, dismissalPolicy: .immediate)
        AppDelegate.currentTimerActivity = nil
        if #available(iOS 17.0, *) { await AppDelegate.showDiary() }
        result(nil)
      }

    case "diaryStart", "diaryUpdate", "diaryEnd":
      guard #available(iOS 17.0, *) else {
        result(FlutterError(code: "UNAVAILABLE", message: "Diary Live Activity requires iOS 17+", details: nil))
        return
      }
      handleDiaryCall(call.method, args: args, result: result)

    case "recordingStart", "recordingUpdate", "recordingEnd", "recordingSaved":
      guard #available(iOS 17.0, *) else {
        result(FlutterError(code: "UNAVAILABLE", message: "Recording Live Activity requires iOS 17+", details: nil))
        return
      }
      handleRecordingCall(call.method, args: args, result: result)

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @available(iOS 17.0, *)
  private func handleRecordingCall(_ method: String, args: [String: Any]?, result: @escaping FlutterResult) {
    let state = AppDelegate.recordingState(from: args)
    switch method {
    case "recordingStart":
      // Zero or less is no limit; a zero-length timer range never ticks.
      let limit = (args?["limitMillis"] as? Double).map { $0 / 1000 }.flatMap { $0 > 0 ? $0 : nil }
      let hardLimit = (args?["hardLimitMillis"] as? Double).map { $0 / 1000 }.flatMap { $0 > 0 ? $0 : nil }
      let attributes = DiaryRecordingActivityAttributes(
        questionNumber: args?["questionNumber"] as? Int,
        questionCount: args?["questionCount"] as? Int,
        limit: limit,
        hardLimit: hardLimit)
      Task {
        if let existing = AppDelegate.currentRecordingActivity {
          await existing.end(nil, dismissalPolicy: .immediate)
        }
        do {
          AppDelegate.currentRecordingActivity = try Activity.request(
            attributes: attributes,
            content: .init(state: state, staleDate: AppDelegate.lastMinuteDate(state, limit: hardLimit)))
          await AppDelegate.hideDiary()
          result(nil)
        } catch {
          result(FlutterError(code: "START_FAILED", message: error.localizedDescription, details: nil))
        }
      }

    case "recordingSaved":
      // The "Saved" card, frozen at the take's length. It is shown as an
      // update, not as the ending content: iOS drops an ended activity from
      // the Dynamic Island at once, so ending straight away would close the
      // island the moment its check was tapped. It ends 10 seconds later.
      let elapsed = (args?["elapsedMillis"] as? Double ?? 0) / 1000
      let saved = DiaryRecordingActivityAttributes.ContentState(
        startDate: nil, pausedElapsed: elapsed, interrupted: false, ready: false, saved: true)
      guard let activity = AppDelegate.currentRecordingActivity else { return result(nil) }
      AppDelegate.currentRecordingActivity = nil
      AppDelegate.savedCardShowing = true
      // The take is over, so nothing else keeps the app running in the
      // background for those 10 seconds.
      let application = UIApplication.shared
      var backgroundTask = UIBackgroundTaskIdentifier.invalid
      backgroundTask = application.beginBackgroundTask { application.endBackgroundTask(backgroundTask) }
      Task {
        let content = ActivityContent(state: saved, staleDate: nil)
        await activity.update(content)
        result(nil)
        try? await Task.sleep(for: .seconds(10))
        await activity.end(content, dismissalPolicy: .immediate)
        AppDelegate.savedCardShowing = false
        await AppDelegate.showDiary()
        application.endBackgroundTask(backgroundTask)
      }

    case "recordingUpdate":
      Task {
        guard let activity = AppDelegate.currentRecordingActivity else { return result(nil) }
        let staleDate = AppDelegate.lastMinuteDate(state, limit: activity.attributes.hardLimit)
        await activity.update(.init(state: state, staleDate: staleDate))
        result(nil)
      }

    default:
      Task {
        await AppDelegate.currentRecordingActivity?.end(nil, dismissalPolicy: .immediate)
        AppDelegate.currentRecordingActivity = nil
        await AppDelegate.showDiary()
        result(nil)
      }
    }
  }

  /// 15 minutes before the diary closes, when the system marks its activity
  /// stale and the view turns to "Diary closes soon" with no app running.
  private static func closingSoonDate(_ closesAt: Date?) -> Date? {
    closesAt?.addingTimeInterval(-15 * 60)
  }

  @available(iOS 17.0, *)
  private func handleDiaryCall(_ method: String, args: [String: Any]?, result: @escaping FlutterResult) {
    let state = DiaryProgressActivityAttributes.ContentState(
      questionNumber: args?["questionNumber"] as? Int ?? 1,
      waiting: args?["waiting"] as? Bool ?? false)
    Task {
      switch method {
      case "diaryStart":
        if let existing = AppDelegate.currentDiaryActivity {
          await existing.end(nil, dismissalPolicy: .immediate)
          AppDelegate.currentDiaryActivity = nil
        }
        let closesAt = (args?["closesAtMillis"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        AppDelegate.diaryAttributes = DiaryProgressActivityAttributes(
          questionCount: args?["questionCount"] as? Int ?? 1,
          closesAt: closesAt)
        AppDelegate.diaryState = state
        // Held back while a recording or timer is showing.
        guard !AppDelegate.othersShowing else { return result(nil) }
        do {
          try AppDelegate.requestDiary()
        } catch {
          return result(FlutterError(code: "START_FAILED", message: error.localizedDescription, details: nil))
        }
      case "diaryUpdate":
        AppDelegate.diaryState = state
        if let activity = AppDelegate.currentDiaryActivity {
          await activity.update(.init(
            state: state, staleDate: AppDelegate.closingSoonDate(activity.attributes.closesAt)))
        }
      default:
        AppDelegate.diaryAttributes = nil
        AppDelegate.diaryState = nil
        await AppDelegate.currentDiaryActivity?.end(nil, dismissalPolicy: .immediate)
        AppDelegate.currentDiaryActivity = nil
      }
      result(nil)
    }
  }

  /// Whether a recording or timer activity is up; both outrank the diary.
  @available(iOS 17.0, *)
  private static var othersShowing: Bool {
    currentTimerActivity != nil || currentRecordingActivity != nil || savedCardShowing
  }

  @available(iOS 17.0, *)
  private static func requestDiary() throws {
    guard let attributes = diaryAttributes, let state = diaryState else { return }
    currentDiaryActivity = try Activity.request(
      attributes: attributes,
      content: .init(state: state, staleDate: closingSoonDate(attributes.closesAt)))
  }

  /// Steps the diary activity aside for a recording or timer. The diary is
  /// kept, to come back in [showDiary].
  @available(iOS 17.0, *)
  private static func hideDiary() async {
    await currentDiaryActivity?.end(nil, dismissalPolicy: .immediate)
    currentDiaryActivity = nil
  }

  /// Brings the open diary's activity back once nothing outranks it. iOS
  /// only starts one from the foreground, so from the background this fails
  /// quietly and [applicationDidBecomeActive] tries again.
  @available(iOS 17.0, *)
  private static func showDiary() async {
    guard diaryAttributes != nil, currentDiaryActivity == nil, !othersShowing else { return }
    try? requestDiary()
  }

  override func applicationDidBecomeActive(_ application: UIApplication) {
    super.applicationDidBecomeActive(application)
    if #available(iOS 17.0, *) {
      Task { await AppDelegate.showDiary() }
    }
  }

  /// When the take enters its last minute, which the Live Activity shows as
  /// "One minute left" once the system marks it stale. [limit] is the hard
  /// limit, never a suggestion. Nil while paused, without a limit, and for
  /// limits of a minute or less, where the whole take would be that state.
  @available(iOS 17.0, *)
  private static func lastMinuteDate(
    _ state: DiaryRecordingActivityAttributes.ContentState, limit: TimeInterval?
  ) -> Date? {
    guard let start = state.startDate, let limit, limit > 60 else { return nil }
    return start.addingTimeInterval(limit - 60)
  }

  /// Running: elapsed counts up from `startDate`. Paused: frozen at `elapsed`.
  @available(iOS 17.0, *)
  private static func recordingState(from args: [String: Any]?) -> DiaryRecordingActivityAttributes.ContentState {
    let elapsed = (args?["elapsedMillis"] as? Double ?? 0) / 1000
    let isPaused = args?["isPaused"] as? Bool ?? false
    return DiaryRecordingActivityAttributes.ContentState(
      startDate: isPaused ? nil : Date().addingTimeInterval(-elapsed),
      pausedElapsed: isPaused ? elapsed : nil,
      interrupted: isPaused && (args?["isInterrupted"] as? Bool ?? false),
      ready: args?["isReady"] as? Bool ?? false)
  }


  override func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    Messaging.messaging().apnsToken = deviceToken
  }

  override func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}
}

/// Joins the m4a segments of one recording into a single file.
///
/// flutter_sound records through AVAudioRecorder, which iOS stops when Siri or
/// a call interrupts it, and resuming that recorder erases the file. So the
/// Dart side records each stretch between interruptions into its own file and
/// asks for them to be joined here once the participant stops.
enum AudioSegmentMerger {
  /// Returns `["path": output, "skipped": [...]]` on success, or a FlutterError. The segments are never
  /// touched, so a failure loses nothing.
  ///
  /// Passthrough first: it copies the AAC data as it is, so it is fast and
  /// lossless. Re-encoding is the fallback for segments whose formats do not
  /// match, which a route change between them could cause.
  static func merge(_ segments: [String], into output: String) async -> Any {
    let composition = AVMutableComposition()
    guard let track = composition.addMutableTrack(
      withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
      return FlutterError(code: "NO_TRACK", message: "Could not create an audio track", details: nil)
    }

    var cursor = CMTime.zero
    // One entry per segment that could not be used, so Dart can report it.
    var skipped: [[String: Any]] = []
    // The first error that cost a segment, reported if no segment survives.
    var firstError: NSError?

    for (index, path) in segments.enumerated() {
      let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? -1
      do {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        // A segment with no audio in it adds nothing, rather than failing the
        // whole recording.
        guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
          skipped.append(["index": index, "size": size, "reason": "no audio track"])
          continue
        }
        let duration = try await asset.load(.duration)
        guard duration.isNumeric, duration > .zero else {
          skipped.append(["index": index, "size": size, "reason": "unusable duration"])
          continue
        }
        try track.insertTimeRange(
          CMTimeRange(start: .zero, duration: duration), of: source, at: cursor)
        cursor = CMTimeAdd(cursor, duration)
      } catch {
        // A truncated segment, say one cut short by an interruption, must not
        // cost the participant the segments that are fine.
        let ns = error as NSError
        var entry: [String: Any] = [
          "index": index, "size": size, "reason": "\(ns.domain) \(ns.code)",
        ]
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
          entry["underlying"] = "\(underlying.domain) \(underlying.code)"
        }
        skipped.append(entry)
        if firstError == nil { firstError = ns }
      }
    }

    // The only code that tells Dart no segment can ever be joined, which is
    // what lets it delete them. Returned only here, once every segment was
    // tried, with the full skipped list so Dart can check that for itself.
    if cursor == .zero {
      var details: [String: Any] = ["segments": skipped]
      if let firstError {
        details["domain"] = firstError.domain
        details["code"] = firstError.code
      }
      return FlutterError(
        code: "NO_USABLE_SEGMENTS",
        message: firstError?.localizedDescription ?? "No segment held any audio",
        details: details)
    }

    let outputURL = URL(fileURLWithPath: output)
    var lastError: String?

    for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
      try? FileManager.default.removeItem(at: outputURL)
      guard let export = AVAssetExportSession(asset: composition, presetName: preset),
            export.supportedFileTypes.contains(.m4a) else { continue }
      export.outputURL = outputURL
      export.outputFileType = .m4a
      await export.export()
      if export.status == .completed { return ["path": output, "skipped": skipped] }
      lastError = export.error?.localizedDescription
    }

    try? FileManager.default.removeItem(at: outputURL)
    return FlutterError(code: "EXPORT_FAILED", message: lastError, details: nil)
  }
}

/// Only the app can ask to continue in the foreground; the widget extension
/// shares the intent but not this.
@available(iOS 18.0, *)
extension ToggleRecordingPauseIntent: ForegroundContinuableIntent {}
