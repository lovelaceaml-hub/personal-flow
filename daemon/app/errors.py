"""Error taxonomy — the exact codes frozen in docs/CONTRACTS.md.

Body shape is pinned by contracts/fixtures/dictate_response_error.json:

    {"error": {"code", "message", "request_id", "retryable", "user_action"}}

Rule from the contract: any non-200, malformed body, or client timeout means the client
shows an error state and NEVER pastes. Messages are written for Anthony, not for a
developer — plain language, and they say what happened to his audio.

Privacy rule: an error message may name a code and a request id. It must never contain
transcript text, clipboard contents, or a device token.
"""

from __future__ import annotations

from dataclasses import dataclass

# code -> (http_status, default message, retryable, user_action)
CATALOG: dict[str, tuple[int, str, bool, str]] = {
    # input / audio
    "invalid_request": (400, "That request was missing something required.", False,
                        "Nothing to do — the app will report the details."),
    "request_conflict": (409, "A different recording was already sent with this id.", False,
                         "Start a new dictation."),
    "unsupported_audio": (415, "That audio format can't be read.", False,
                          "Record again from the app."),
    "audio_corrupt": (400, "The recording couldn't be read. It is still saved on this Mac.", True,
                      "Try Retry from the menu."),
    "audio_too_long": (413, "That recording is longer than the current limit.", False,
                       "Raise the limit in Settings, or dictate in shorter passes."),
    # permission
    "microphone_denied": (403, "Microphone access is off for Personal Flow.", False,
                          "Turn it on in System Settings, Privacy & Security, Microphone."),
    "accessibility_denied": (403, "Accessibility access is off for Personal Flow.", False,
                             "Turn it on in System Settings, Privacy & Security, Accessibility."),
    "keyboard_full_access_off": (403, "The keyboard needs Full Access to reach this Mac.", False,
                                 "Settings, General, Keyboard, Keyboards, Personal Flow, Allow Full Access."),
    "app_group_unavailable": (500, "The shared container isn't available.", True, "Reopen Personal Flow."),
    # service
    "daemon_unreachable": (503, "Personal Flow's background service isn't answering.", True,
                           "It restarts on its own — try again in a few seconds."),
    "model_missing": (500, "A speech model isn't downloaded.", False, "Run scripts/fetch-models.sh."),
    "ffmpeg_missing": (500, "The audio decoder is missing.", False, "Reinstall the daemon."),
    "asr_failure": (500, "Transcription failed. Your recording is saved and can be retried.", True,
                    "Use Retry from the menu — the audio was kept."),
    "polish_failed": (500, "The cleanup step failed.", True, "The raw text is still in History."),
    "polish_timeout": (504, "The cleanup step took too long.", True, "The raw text is still in History."),
    "worker_crashed": (500, "The cleanup helper stopped unexpectedly.", True, "Try again."),
    "out_of_memory": (500, "This Mac ran out of memory for the model.", True,
                      "Close a few apps and try again."),
    "busy_timeout": (503, "That request waited too long behind other work.", True, "Try again."),
    # Client-generated only — a 200 whose body the client cannot parse. The contract's
    # "malformed body -> never paste" rule requires a name for this failure, and it had
    # none; added in Phase 1 as an additive change (docs/CONTRACTS.md updated to match).
    # The daemon never emits it; it exists so both runtimes use the same word.
    "invalid_response": (500, "The reply from the background service didn't make sense.", True,
                         "Try again — the recording was kept."),
    # lifecycle
    "cancelled": (409, "That dictation was cancelled.", False, "Start a new one."),
    "stale_request": (409, "That result arrived too late to use.", False, "Start a new dictation."),
    "queue_expired": (409, "That request expired before it could run.", True, "Try again."),
    "session_dead": (409, "The phone session ended.", False, "Open Personal Flow on your iPhone."),
    "network_unreachable": (503, "This Mac couldn't be reached.", True, "Check Tailscale and try again."),
    "secure_input_active": (409, "A password field is active, so nothing was pasted.", False,
                            "The text was copied — paste it yourself when it's safe."),
    # Phase 4. The rewrite came back and the guards refused it, so nothing was pasted and
    # the selection is untouched. Retryable because saying the instruction differently is
    # very often all it takes.
    "command_rejected": (409, "That rewrite didn't look right, so your text was left alone.", True,
                         "Nothing changed. Try again, or word the instruction differently."),
    # Phase 4. He held the Command key with nothing selected.
    "no_selection": (400, "Nothing was selected, so there was nothing to rewrite.", False,
                     "Select some text first, then hold Right ⌥ and say what to do with it."),
    "pasteboard_changed": (409, "The clipboard changed, so it was left alone.", False, "Nothing to do."),
    "not_found": (404, "That item doesn't exist.", False, "Refresh and try again."),
    # auth / signing
    "unauthorized": (401, "This device isn't paired with Personal Flow.", False,
                     "Pair it again from Settings."),
    "pairing_expired": (401, "The pairing code expired.", False, "Generate a new one."),
    "profile_expiring": (200, "The iPhone app's signature expires soon.", True, "It re-signs itself nightly."),
    "profile_expired": (403, "The iPhone app's signature expired.", False, "Re-install from the Mac."),
    "install_failed": (500, "Installing to the iPhone failed.", True, "Check the cable or Wi-Fi and retry."),
}


@dataclass
class PFError(Exception):
    """The only exception the API converts into a contract error body."""

    code: str
    request_id: str | None = None
    message: str | None = None

    def __post_init__(self) -> None:
        if self.code not in CATALOG:
            # A typo'd code must be loud, not silently returned to a client.
            raise ValueError(f"unknown error code: {self.code}")
        super().__init__(self.code)

    @property
    def status_code(self) -> int:
        return CATALOG[self.code][0]

    def body(self) -> dict:
        status, message, retryable, action = CATALOG[self.code]
        return {
            "error": {
                "code": self.code,
                "message": self.message or message,
                "request_id": self.request_id,
                "retryable": retryable,
                "user_action": action,
            }
        }
