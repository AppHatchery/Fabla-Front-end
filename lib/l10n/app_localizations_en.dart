// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get welcomeToFabla => 'Welcome to Fabla!';

  @override
  String get fableLoginDescription =>
      'Fabla is a tool for daily experience research, audio diaries and more';

  @override
  String get studyID => 'Study String';

  @override
  String get enterYourStudyString => 'Enter the study string...';

  @override
  String get verifyingStudyID => 'Verifying...';

  @override
  String get hangOnTight =>
      'Hang tight while we verify the study string - \nalmost there!';

  @override
  String get studyInformation => 'Study Information';

  @override
  String get belowIsInformation =>
      'Below is the study information associated with this study string.';

  @override
  String get studyName => 'Study Name';

  @override
  String get studyDuration => 'Study Duration';

  @override
  String get researcherName => 'Researcher Name';

  @override
  String get viewStudyDetails => 'View Study Details';

  @override
  String get confirmJoining => 'Confirm Joining';

  @override
  String get thisIsntRight => 'This isn’t right - take me back';

  @override
  String get participantLogin => 'Participant Login';

  @override
  String get participantLoginDescription =>
      'Please enter the participant ID you were given by the researchers here.';

  @override
  String get participantID => 'Participant ID';

  @override
  String get enterYourParticipantID => 'Enter your participant ID...';

  @override
  String get login => 'Login';

  @override
  String get needHelpWithParticipantID => 'Need help with the participant ID?';

  @override
  String get needHelpWithStudyID => 'Need help with the study String?';

  @override
  String get contactUs => 'Contact Us';

  @override
  String get studyStringError =>
      'Oops! We cannot access your study without a valid Study String.';

  @override
  String get your => 'Your';

  @override
  String get alphanumericcode =>
      'is an alphanumeric code (e.g. ABC123) shared by your researcher to grant you access to your study on Fabla';

  @override
  String get ifYouNeedHelpPopUP => 'If you need help with your';

  @override
  String get youMay => 'you may';

  @override
  String get reachOut => 'or reach out to your researcher directly!';

  @override
  String get whatIsMyStudyString => 'What\'s my Study String?';

  @override
  String get studyStringEmpty =>
      'Oops! We cannot access your study without a valid Study String.';

  @override
  String get participantIDEmpty =>
      'Oops! We cannot access your study without a valid Participant ID.';

  @override
  String get participantIDError =>
      'Oops! We do not have this ID in the participant list. Please check your email and try again.';

  @override
  String get signingIn => 'Signing in...';

  @override
  String get hangOn =>
      'Hang tight while we verify the study string - \nalmost there!';

  @override
  String get welcome => 'Welcome';

  @override
  String get youveCheckedIn => '\nYou\'ve checked in!';

  @override
  String get welcomeDescription =>
      'You are now checked into our study. Thank you so much for joining our research!';

  @override
  String get continueText => 'Continue';

  @override
  String get preferredName => 'Enter Your Preferred Name';

  @override
  String get turnOnNotificationsTimely =>
      'Turn on notifications for timely reminders!';

  @override
  String get makeSureYouHaveSoundOn =>
      'Make sure you have sound on to catch these alerts on time';

  @override
  String get batterySaverText =>
      'Oops! It looks like your phone is in battery-saving mode. This may affect your ability to receive diary notifications. To ensure the study runs smoothly, we recommend turning off battery-saving mode.';

  @override
  String get notificationWarning =>
      'Oops! We recommend you turn ON notifications to allow Fabla to send you reminders to complete the study, otherwise you might not know when to submit the diaries and measures needed for this study.';

  @override
  String get openSettings => 'Open Settings';

  @override
  String get enableMicPermission =>
      'Oops! You need to enable microphone access to use the recording diary.';

  @override
  String get testMicText => 'Let\'s test your microphone, say something';

  @override
  String get micAccessText => 'Great, next enable microphone access';

  @override
  String get needToEnableLocation =>
      'Oops! You need to enable location access to participate in the study.';

  @override
  String get locationAccessText => 'Let\'s enable access to your location.';

  @override
  String get needToEnableCamera =>
      'Oops! You need to enable camera access to participate in the study.';

  @override
  String get cameraAccessText => 'Let\'s enable access to your camera.';

  @override
  String get testCameraFeed => 'Let\'s test the camera feed.';

  @override
  String get justFewMoreQuestions =>
      'You’re almost done! Just a few more questions to personalize your study';

  @override
  String get settingsThingsUp => 'Setting up...';

  @override
  String get hangTight =>
      'Hang tight while we set things up for you - \nalmost there!';

  @override
  String get studyPlan => 'Study Plan';

  @override
  String studyPlanText(String name) {
    return 'All set $name, here is your study schedule';
  }

  @override
  String get onboardingError => 'Uh oh, looks like something went wrong!';

  @override
  String get onboardingNoInternet =>
      'Uh oh, looks like your internet might be slow or disconnected!';

  @override
  String get aBlueDotStudyPlanCalendar =>
      'A blue dot on the calendar indicates at least one survey is scheduled for that date.';

  @override
  String get getStarted => 'Get Started';

  @override
  String get welcomeLetsGetStarted => 'Welcome, \nLet\'s Get Started';

  @override
  String finishedText(Object icon) {
    return 'Congratulations! $icon You are all set! Your participation is invaluable to our research. We\'re thrilled to have you on board!';
  }

  @override
  String get today => 'Today';

  @override
  String get yesterday => 'Yesterday';

  @override
  String get todaysGoal => 'Today\'s Goal';

  @override
  String get noDailyGoalToday => 'There\'s no daily goal today';

  @override
  String get weeklyGoal => 'Weekly Goal';

  @override
  String get todaysEntries => 'Today\'s Entries';

  @override
  String get readyToStart => 'Ready to Start';

  @override
  String get onGoing => 'Ongoing';

  @override
  String get submitted => 'Submitted';

  @override
  String get awaitingSubmission => 'Awaiting Submission';

  @override
  String get missed => 'Missed';

  @override
  String get multipleSubmissionsAllowed => 'Multiple submission allowed';

  @override
  String get noResponsesRecordedYet => 'No Response Recorded Yet';

  @override
  String get noResponsesRecordedYetBody =>
      'Your past responses will be available here as you progress through the study.';

  @override
  String get study => 'Study';

  @override
  String get history => 'History';

  @override
  String get settings => 'Settings';

  @override
  String get incentivesEarned => 'Incentives Earned';

  @override
  String get compensationDetails => 'Compensation Details';

  @override
  String get totalCompensation => 'Total Compensation';

  @override
  String get howAreIncentivesCalculated => 'How are incentives calculated?';

  @override
  String get totalEntries => 'Total Entries';

  @override
  String get each => 'Each';

  @override
  String get total => 'Total';

  @override
  String bonusText(int required, int total) {
    return 'Bonus When You Complete $required/$total';
  }

  @override
  String get getYourBonus => 'Get Your Bonus';

  @override
  String get totalCompletion => 'Total Completion';

  @override
  String get studyCalendar => 'Study Calendar';

  @override
  String get pastEntries => 'Past Entries';

  @override
  String get todaysCalendarEntries => 'Today\'s entries';

  @override
  String get upComingEntries => 'Upcoming entries';

  @override
  String get availableUntil => 'Available Until:';

  @override
  String get opensAt => 'Opens At:';

  @override
  String get studyDetails => 'Study Details';

  @override
  String get lastUpdated => 'Last Updated:';

  @override
  String get viewDetials => 'View Details';

  @override
  String get updateStudy => 'Update Study';

  @override
  String get contactResearcher => 'Contact Researcher';

  @override
  String get participantDetails => 'Participant Details';

  @override
  String get dateJoined => 'Date Joined';

  @override
  String get onboardingSurvey => 'Onboarding Survey';

  @override
  String get onboardingCompletedText => 'Completed';

  @override
  String get microphone => 'Microphone';

  @override
  String get enableMicAccess => 'Enable Microphone Access';

  @override
  String get micAccessTextSettings =>
      'You must enable microphone Access to record audio diaries.';

  @override
  String get reminders => 'Reminders';

  @override
  String get reminderText =>
      'Set personalized reminders in addition to Fabla’s default notifications.';

  @override
  String get addReminder => '+ Add Reminder';

  @override
  String get poweredByAppHatchery => 'Powered by AppHatchery';

  @override
  String get leaveStudy => 'Leave Study';

  @override
  String get studyUpdateRemote => 'Your study has an update';

  @override
  String get studyUpdateRemoteTextOne =>
      'Your researcher has made an update to the study, which may include changes to wording or instructions. Please update to continue with the latest version.';

  @override
  String get studyUpdateRemoteTextTwo =>
      'If you have questions about the changes, please contact your researcher.';

  @override
  String get updateNow => 'Update Now';

  @override
  String get updatingStudy => 'Updating Study';

  @override
  String get updatingStudyText =>
      'Hang tight! We\'re updating the experiment content. This won\'t take long!';

  @override
  String get studyUpdateSuccessful => 'Study Update Successful';

  @override
  String get studyUpdateSuccessfulText =>
      'Your study has been updated to the latest version.';

  @override
  String get studyUpdateFailed => 'Study Update Failed';

  @override
  String get studyUpdateFailedInternetText =>
      'Your study was not updated. Please check your internet connection and try again or update later under ';

  @override
  String get studyUpdateFailedInternetTextTwo => '“Settings > Study Details”';

  @override
  String get studyUpdateFailedText =>
      'Your study was not updated. Retry update or try later under ';

  @override
  String get retryUpdate => 'Retry Update';

  @override
  String get updateLater => 'Update Later';

  @override
  String get studyUpdateFailedHelpText => 'If the issue persists, ';

  @override
  String get studyUpdateWarning => 'Waring';

  @override
  String get studyUpdateWarningText =>
      'You are trying to make a manual update to the study. Only proceed if you have received a request from your researcher to update your study.';

  @override
  String get studyUpdateFailedPendingDiaries1 => 'You have ';

  @override
  String get studyUpdateFailedPendingDiaries2 =>
      'diaries submitted or pending submissions ';

  @override
  String get studyUpdateFailedPendingDiaries3 =>
      'for the day. You cannot update the study right now. Please check again at the start of tomorrow.';

  @override
  String get takeMeBack => 'Take Me Back';

  @override
  String get proceed => 'Proceed';

  @override
  String get leaveStudyTitle => 'Are you sure you want to leave this study?';

  @override
  String get leaveStudyText1 =>
      'This action is final. All data stored on this device will be ';

  @override
  String get leaveStudyText2 => ' permanently removed.';

  @override
  String get leaveStudyNote => 'Note: ';

  @override
  String get leaveStudyText3 => 'You are exiting the daily diary component ';

  @override
  String get leaveStudyonly => 'only.  ';

  @override
  String get leaveStudyText4 =>
      'To completely withdraw from the research study and have your data removed, please contact the research team.';

  @override
  String get question => 'Question';

  @override
  String get responseSummary => 'Response Summary';

  @override
  String get submitMyResponse => 'Submit My Response';

  @override
  String get editResponse => 'Edit Response';

  @override
  String get backToSummary => 'Back To Summary';

  @override
  String get typeMyAnswer => 'Type My Answer';

  @override
  String get pleaseTypeYourAnswer => 'Please type your answer:';

  @override
  String get typeYourResponseHere => 'Type your response here';

  @override
  String get oK => 'OK';

  @override
  String get myAnswer => 'My Answer';

  @override
  String get deleteYourResponse => 'Do you want to delete your response?';

  @override
  String get youWontBeAbleToUndoThisAction =>
      'You won\'t be able to undo this action';

  @override
  String get deleteButton => 'Delete';

  @override
  String get cancelButton => 'Cancel';

  @override
  String get recordMyResponse => 'Record My Response';

  @override
  String get or => 'OR';

  @override
  String get startRecording => 'Start Recording';

  @override
  String get recording => 'Recording';

  @override
  String get resumeRecording => 'Resume Recording';

  @override
  String get saveRecording => 'Save Recording';

  @override
  String get takePicture => 'Take a Picture';

  @override
  String get addAnotherPicture => 'Add Another Picture';

  @override
  String get takeVideo => 'Take a Video';

  @override
  String get timeLength => 'Time Length';

  @override
  String get startTimer => 'Start Timer Now';

  @override
  String get timesUp => 'Time\'s Up!';

  @override
  String get stop => 'Stop';

  @override
  String get save => 'SAVE';

  @override
  String get webViewButton => 'Tap here to respond';

  @override
  String get clickNext => 'Please click ‘Next’ to proceed';

  @override
  String get thankYou => 'Thank you';

  @override
  String get completedSurvey => 'Have you completed the survey?';

  @override
  String get webviewYesDone => 'Yes, I’m done';

  @override
  String get webviewNo => 'No, take me back';

  @override
  String get webviewFinish => 'Finish';

  @override
  String get unableToCompleteWebview => 'Unable to Complete';

  @override
  String get webSurvey => 'Web Survey';

  @override
  String get youCanReachOutTo =>
      'You can reach out to the researcher to complete it.';

  @override
  String get tryAgain => 'Try Again';

  @override
  String get connectionIssue => 'Connection Issue';

  @override
  String get noInternetConnection => 'No Internet Connection';

  @override
  String get connectionIssueText =>
      'It looks like your internet might be slow or disconnected. Please check your connection. You need internet to start this entry.';

  @override
  String get noInternetConnectionText =>
      'We’re unable to load the survey due to no internet connection. Reconnect or skip to continue. If you skip, you won’t be able to submit the web survey later, but your remaining responses will still be recorded.';

  @override
  String get areYouOffline => 'Are you currently offline?';

  @override
  String get yesImOffline => 'Yes, I\'m Offline';

  @override
  String get skip => 'Skip';

  @override
  String get permissionIssue => 'Berechtigungsproblem';

  @override
  String get pageNotFound => 'Seite nicht gefunden';

  @override
  String get pleaseTryAgin => 'Bitte versuche es erneut';

  @override
  String get submissionError => 'Fehler beim Absenden';

  @override
  String get serverError => 'Serverfehler';

  @override
  String get inputError => 'Eingabefehler';

  @override
  String get permissionIssueText =>
      'You don’t have permission to access this page. Contact the researcher or skip. If you skip, you won’t be able to submit the web survey later, but your other responses will be saved.';

  @override
  String get pageNotFoundText =>
      'he web survey you’re trying to open isn’t available. Contact the researcher or skip. If you skip, you won’t be able to submit it later, but your other responses will be saved.';

  @override
  String get pleaseTryAginText =>
      'It’s taking too long or there were too many requests. Try again shortly or skip. If you skip, you won’t be able to submit it later, but your other responses will be saved.';

  @override
  String get submissionErrorText =>
      'We couldn’t save your form. Try again or skip. If you skip, you won’t be able to submit it later, but your other responses will be saved.';

  @override
  String get serverErrorText =>
      'Something went wrong on our end. Try again later or skip. If you skip, you won’t be able to submit it later, but your other responses will be saved.';

  @override
  String get inputErrorText =>
      'Something seems wrong with what you entered. Please review and try again, or choose to skip. If you skip, you won’t be able to submit the web survey later, but your other responses will be saved.';

  @override
  String get noInternetText =>
      'It looks like your internet might be slow or disconnected. Please check your connection. You need internet to start this entry.';

  @override
  String weeklyGoalSubmitPrompt(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'entries',
      one: 'entry',
    );
    return 'Submit at least $count $_temp0 this week to complete your goal.';
  }

  @override
  String get studyCalendarNoLogged =>
      'No days logged yet - Make sure to look out for your upcoming diaries';

  @override
  String studyCalendarActiveDays(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count days active - You’re doing GREAT! Keep working towards the goals',
      one: '1 day active - You’re doing GOOD! Keep working towards the goals',
    );
    return '$_temp0';
  }

  @override
  String bonusMessage(int count, String bonus) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more entries to your $bonus bonus!',
      one: '1 more entry to your $bonus bonus!',
    );
    return '$_temp0';
  }

  @override
  String get webviewSurveySaved => 'Survey response collected';

  @override
  String webviewNotSkipped(String errorText) {
    return 'Item was skipped due to: $errorText';
  }

  @override
  String get edit => ' Edit';

  @override
  String get noInternetHome =>
      'You can continue logging your diary. Your data will be saved securely on this device, and you’ll need to upload it once you’re back online.';

  @override
  String get retryUpload => 'Retry Upload';

  @override
  String get uploadFailed => 'Upload Failed';

  @override
  String get uploadFailedTitle => 'Upload failed';

  @override
  String uploadFailedBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count diary submissions could not be uploaded and are still pending',
      one: '1 diary submission could not be uploaded and is still pending',
    );
    return '$_temp0';
  }

  @override
  String get returnHome => 'Return Home';

  @override
  String get thanksForYourResponse => 'Thanks for your response!';

  @override
  String get thanksForYourResponseText =>
      'Your input is incredibly valuable for our study\'s progress. We can\'t wait to hear from you again soon!';

  @override
  String get entriesToBeUploaded => 'Entries to be uploaded';

  @override
  String get uploadInProgress => 'Uploading in Progress';

  @override
  String get uploadInProgressText =>
      'Please wait until all your submissions are uploaded.';

  @override
  String get failedSubmissionCardTitle => 'Diary Saved for Submission';

  @override
  String get failedSubmissionCardText =>
      'Your entry is saved on your phone. You can submit it once you get back online.';

  @override
  String get submitErrorTitle => 'Oops! Something went wrong.';

  @override
  String get submitErrorText =>
      'Don\'t worry! We\'re here to help. Please reach out for assistance at';
}
