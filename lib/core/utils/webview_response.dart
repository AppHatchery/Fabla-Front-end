/// Prefix of the stored (English) webview response when the survey was skipped.
/// The stored value is data and is matched by [isWebviewSkipped], so it must
/// stay untranslated; only what is shown to the user is localized.
const webviewSkippedPrefix = "Item was skipped due to:";

bool isWebviewSkipped(String? response) =>
    response?.contains(webviewSkippedPrefix) ?? true;

/// The reason part of a skipped webview response, without the English prefix.
String webviewSkipReason(String? response) {
  final value = response ?? "";
  final index = value.indexOf(webviewSkippedPrefix);
  if (index == -1) return value;
  return value.substring(index + webviewSkippedPrefix.length).trim();
}
