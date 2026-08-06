/// The dictation core the app and the keyboard now share.
///
/// Phase 3B moved `DeviceCredentials`, `DaemonEndpoint`, `DictateClient`, `DictationSpool`,
/// `DictationRecorder` and `DictationAudioFormat` out of this package and into
/// `KeyboardCore`, because the keyboard became the primary client and an extension cannot
/// link an app-only package. Re-exporting them means every existing caller — the app's
/// views, `SessionHost`, `VerifyPhonePath` and the tests — still says `import AppCore` and
/// gets the same symbols at the same names.
///
/// `KeyboardCoreExportTests` fails if this line is ever removed, so the re-export cannot
/// quietly disappear and take a dozen call sites with it.
@_exported import KeyboardCore
