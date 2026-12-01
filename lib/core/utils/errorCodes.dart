import 'package:audio_diaries_flutter/l10n/app_localizations.dart';
import 'package:webview_flutter/webview_flutter.dart';

// Error code groups and helper class

//server side error codes
class HttpErrorGroups {
  static const inputOrFormErrors = [
    400,
    406,
    411,
    412,
    413,
    414,
    415,
    416,
    417,
    422,
    431,
  ];
  static const loginOrPermissionErrors = [401, 402, 403, 407, 511];
  static const pageNotFoundErrors = [404, 405, 410, 451];
  static const slowOrLostConnectionErrors = [408, 504];
  static const duplicateOrConflictErrors = [409, 423, 424, 425, 428, 429];
  static const serverOrSystemFailureErrors = [
    421,
    426,
    500,
    501,
    502,
    503,
    505,
    506,
    507,
    508,
    509,
    510
  ];

  static String getErrorMessage(AppLocalizations l10n, int statusCode) {
    if (inputOrFormErrors.contains(statusCode)) {
      return l10n.inputErrorText;
    } else if (loginOrPermissionErrors.contains(statusCode)) {
      return l10n.permissionIssueText;
    } else if (pageNotFoundErrors.contains(statusCode)) {
      return l10n.pageNotFoundText;
    } else if (slowOrLostConnectionErrors.contains(statusCode)) {
      return l10n.pleaseTryAginText;
    } else if (duplicateOrConflictErrors.contains(statusCode)) {
      return l10n.submissionErrorText;
    } else if (serverOrSystemFailureErrors.contains(statusCode)) {
      return l10n.serverErrorText;
    }
    return l10n.noInternetText;
  }

  static String getErrorTitle(AppLocalizations l10n, int statusCode) {
    if (inputOrFormErrors.contains(statusCode)) {
      return l10n.inputError;
    } else if (loginOrPermissionErrors.contains(statusCode)) {
      return l10n.permissionIssue;
    } else if (pageNotFoundErrors.contains(statusCode)) {
      return l10n.pageNotFound;
    } else if (slowOrLostConnectionErrors.contains(statusCode)) {
      return l10n.pleaseTryAgin;
    } else if (duplicateOrConflictErrors.contains(statusCode)) {
      return l10n.submissionError;
    } else if (serverOrSystemFailureErrors.contains(statusCode)) {
      return l10n.serverError;
    }
    return l10n.connectionIssue;
  }

  static String getErrorButtonText(AppLocalizations l10n, int statusCode) {
    if (loginOrPermissionErrors.contains(statusCode) ||
        pageNotFoundErrors.contains(statusCode)) {
      return l10n.contactResearcher;
    }
    return l10n.tryAgain;
  }

  static String getErrorIcon(int statusCode) {
    if (inputOrFormErrors.contains(statusCode)) {
      return "assets/images/icons/content_paste_off.png";
    } else if (loginOrPermissionErrors.contains(statusCode)) {
      return "assets/images/icons/lock.png";
    } else if (pageNotFoundErrors.contains(statusCode)) {
      return "assets/images/icons/link_off.png";
    } else if (slowOrLostConnectionErrors.contains(statusCode)) {
      return "assets/images/icons/paceError.png";
    } else if (duplicateOrConflictErrors.contains(statusCode)) {
      return "assets/images/icons/scan_delete.png";
    } else if (serverOrSystemFailureErrors.contains(statusCode)) {
      return "assets/images/icons/database_off.png";
    }
    return "assets/images/icons/link_off.png";
  }

  static bool getConnectionStatus(int statusCode) {
    if (inputOrFormErrors.contains(statusCode) ||
        loginOrPermissionErrors.contains(statusCode) ||
        pageNotFoundErrors.contains(statusCode) ||
        slowOrLostConnectionErrors.contains(statusCode) ||
        duplicateOrConflictErrors.contains(statusCode) ||
        serverOrSystemFailureErrors.contains(statusCode)) {
      return true;
    }
    return false;
  }

  static WebViewError getWebViewError(AppLocalizations l10n, int statusCode) {
    return WebViewError(
      code: statusCode,
      title: getErrorTitle(l10n, statusCode),
      message: getErrorMessage(l10n, statusCode),
      icon: getErrorIcon(statusCode),
      buttonText: getErrorButtonText(l10n, statusCode),
      contactResearcher: loginOrPermissionErrors.contains(statusCode) ||
          serverOrSystemFailureErrors.contains(statusCode) ||
          pageNotFoundErrors.contains(statusCode),
      connected: getConnectionStatus(statusCode),
    );
  }
}

//client side error codes
class WebResourceErrorGroups {
  static const loginOrPermissionErrors = [
    WebResourceErrorType.authentication,
    WebResourceErrorType.proxyAuthentication,
  ];

  static const pageNotFoundErrors = [
    WebResourceErrorType.fileNotFound,
    WebResourceErrorType.unsupportedScheme,
    WebResourceErrorType.unknown,
    WebResourceErrorType.hostLookup
  ];

  static const slowOrLostConnectionErrors = [
    WebResourceErrorType.timeout,
    WebResourceErrorType.connect,
    WebResourceErrorType.io,
  ];

  static const duplicateOrConflictErrors = [
    WebResourceErrorType.redirectLoop,
    WebResourceErrorType.tooManyRequests,
  ];

  static const serverOrSystemFailureErrors = [
    WebResourceErrorType.failedSslHandshake,
    WebResourceErrorType.webContentProcessTerminated,
    WebResourceErrorType.webViewInvalidated,
  ];

  static const inputOrFormErrors = [
    WebResourceErrorType.badUrl,
    WebResourceErrorType.unsupportedAuthScheme,
  ];

  static String getErrorTitle(
      AppLocalizations l10n, WebResourceErrorType errorType) {
    if (loginOrPermissionErrors.contains(errorType)) {
      return l10n.permissionIssue;
    } else if (pageNotFoundErrors.contains(errorType)) {
      return l10n.pageNotFound;
    } else if (slowOrLostConnectionErrors.contains(errorType)) {
      return l10n.connectionIssue;
    } else if (duplicateOrConflictErrors.contains(errorType)) {
      return l10n.submissionError;
    } else if (serverOrSystemFailureErrors.contains(errorType)) {
      return l10n.serverError;
    } else if (inputOrFormErrors.contains(errorType)) {
      return l10n.inputError;
    }
    return l10n.connectionIssue;
  }

  static String getErrorMessage(
      AppLocalizations l10n, WebResourceErrorType errorType) {
    if (loginOrPermissionErrors.contains(errorType)) {
      return l10n.permissionIssueText;
    } else if (pageNotFoundErrors.contains(errorType)) {
      return l10n.pageNotFoundText;
    } else if (slowOrLostConnectionErrors.contains(errorType)) {
      return l10n.pleaseTryAginText;
    } else if (duplicateOrConflictErrors.contains(errorType)) {
      return l10n.submissionErrorText;
    } else if (serverOrSystemFailureErrors.contains(errorType)) {
      return l10n.serverErrorText;
    } else if (inputOrFormErrors.contains(errorType)) {
      return l10n.inputErrorText;
    }
    return l10n.noInternetText;
  }

  static String getErrorButtonText(
      AppLocalizations l10n, WebResourceErrorType errorType) {
    if (loginOrPermissionErrors.contains(errorType) ||
        pageNotFoundErrors.contains(errorType)) {
      return l10n.contactResearcher;
    }
    return l10n.tryAgain;
  }

  static String getErrorIcon(WebResourceErrorType errorType) {
    if (loginOrPermissionErrors.contains(errorType)) {
      return "assets/images/icons/lock.png";
    } else if (pageNotFoundErrors.contains(errorType)) {
      return "assets/images/icons/link_off.png";
    } else if (slowOrLostConnectionErrors.contains(errorType)) {
      return "assets/images/icons/paceError.png";
    } else if (duplicateOrConflictErrors.contains(errorType)) {
      return "assets/images/icons/scan_delete.png";
    } else if (serverOrSystemFailureErrors.contains(errorType)) {
      return "assets/images/icons/database_off.png";
    } else if (inputOrFormErrors.contains(errorType)) {
      return "assets/images/icons/content_paste_off.png";
    }
    return "assets/images/icons/link_off.png";
  }

  static bool getConnectionStatus(WebResourceErrorType errorType) {
    if (inputOrFormErrors.contains(errorType) ||
        loginOrPermissionErrors.contains(errorType) ||
        pageNotFoundErrors.contains(errorType) ||
        slowOrLostConnectionErrors.contains(errorType) ||
        duplicateOrConflictErrors.contains(errorType) ||
        serverOrSystemFailureErrors.contains(errorType)) {
      return true;
    }
    return false;
  }

  static WebViewError getWebViewError(
      AppLocalizations l10n, WebResourceErrorType errorType) {
    return WebViewError(
        errorType: errorType,
        title: getErrorTitle(l10n, errorType),
        message: getErrorMessage(l10n, errorType),
        icon: getErrorIcon(errorType),
        buttonText: getErrorButtonText(l10n, errorType),
        contactResearcher: loginOrPermissionErrors.contains(errorType) ||
            serverOrSystemFailureErrors.contains(errorType) ||
            pageNotFoundErrors.contains(errorType),
        connected: getConnectionStatus(errorType));
  }

  static WebViewError getNoInternetWebViewError(AppLocalizations l10n,
      {bool initial = false}) {
    return WebViewError(
        title: initial ? l10n.connectionIssue : l10n.noInternetConnection,
        message:
            initial ? l10n.connectionIssueText : l10n.noInternetConnectionText,
        icon: initial
            ? "assets/images/icons/link_off.png"
            : "assets/images/icons/android_wifi_3_bar_off.png",
        buttonText: l10n.tryAgain,
        contactResearcher: false,
        connected: initial ? false : true);
  }
}

class WebViewError {
  final int? code;
  final WebResourceErrorType? errorType;
  final String title;
  final String message;
  final String icon;
  final String buttonText;
  final bool contactResearcher;
  final bool connected;

  WebViewError({
    this.code,
    this.errorType,
    required this.title,
    required this.message,
    required this.icon,
    required this.buttonText,
    this.contactResearcher = false,
    this.connected = true,
  });
}
