# 0.1.16

- Mix a background sound of any length into an AlarmKit voice sound. `prepareSystemSound` decoded the whole background into memory, so a three-minute background with a ten-second voice failed with "The alarm sound exceeds the audio preparation memory limit." The background is now read in small chunks, and the 128 MiB limit applies to the voice only.
- Report a missing sound asset as `WarmAlarmSoundRenderer` code 5 and an empty system sound path as code 6. Code 4 now means the memory limit only.

# 0.1.15

- Honor `WarmAlarmSnooze.maxCount` in the User Notifications backend: once one occurrence has been snoozed `maxCount` times, the snoozed ring and its fallback chain use a Stop-only category, and a `maxCount` of 0 never offers Snooze. A null `maxCount` keeps Snooze on every ring.
- Count snoozes per occurrence. The count starts again when the alarm is scheduled again with the same id, when it is cancelled, and when the snoozed ring of a recurring alarm is stopped; a Snooze from a new weekly occurrence counts as that occurrence's first snooze.
- Ignore and log a Snooze response that arrives after the limit is reached, and keep the ring playing.
- Persist `maxCount` and the count with the stored schedule, rebuild the same categories on recovery, and return `maxCount` from `getScheduledAlarms`. Schedules stored by an earlier release load with no limit.
- Report `unsupportedSnoozeLimit` after any wake-check and fade warnings and before native warnings when `maxCount` is set but AlarmKit performs the snooze. A schedule that falls back to User Notifications honors the limit instead.
- Require platform interface 0.3.0 for `WarmAlarmSnooze.maxCount`.

# 0.1.14

- Apply `fadeInDuration` on the plugin `AVAudioPlayer` as a linear fade from silence to `volume`, or to 1.0 when `volume` is null, in 10 steps or one step per 100 ms, whichever is fewer. `fadeSteps` still wins when both are set, and a zero duration plays without a fade.
- Report `unsupportedFadeIn` after any wake-check warning and before native warnings when `fadeInDuration` or `fadeSteps` requests a fade but AlarmKit or the default notification sound plays the alarm instead of the plugin player.
- Start the `volumeEnforced` 1-second volume enforcer after the last fade step, so it no longer interrupts a `fadeInDuration` ramp or `fadeSteps` fade.
- Require platform interface 0.2.0.

# 0.1.13

- Return wake-check and native scheduling warnings as separate read-only list entries, keeping `warning` as the first entry or null.
- Preserve AlarmKit configuration, runtime fallback, and notification-capacity warnings separately instead of joining their messages.
- Require platform interface 0.1.8 for the warning-list constructor.

# 0.1.12

- Preserve host notification categories and apply distinct custom Stop/Snooze titles in the User Notifications backend.
- Report missing or failed custom audio and request notification sound for foreground fallback.
- Scope Stop and Snooze playback teardown to the matching alarm occurrence, and let an accepted delivery replace earlier playback before resolving its own source.
- Restore native default sound for foreground notifications when no custom player owns audio.
- Preserve unrelated host notifications when cancelling plugin alarms.
- Restore the previous User Notifications schedule and pending requests when replacement registration fails, and report incomplete recovery as a scheduling rollback failure.
- Bundle required-reason privacy declarations for app-local UserDefaults and generated-sound file timestamps in CocoaPods and SwiftPM distributions.
- Clarify kill-warning lifecycle behavior and pending-only cancellation on reactivation.
- Require platform interface 0.1.7 for the coordinated 0.1.7 / 0.1.8 release.

# 0.1.11

- Report an unsupported wake-check request in the typed schedule warning while preserving native warning text.
- Require platform interface 0.1.5 for the warning code.

# 0.1.10

- Persist native alarm events until Dart acknowledges delivery, including retry after acknowledgement storage failures.
- Match AlarmKit capabilities to current authorization and require both host Live Activity flags for Snooze countdowns.
- Align file and asset audio source precedence with the public contract.
- Add an opt-in custom ActivityKit adapter for starting, updating, and ending alarm-status Live Activities without a push server.
- Add runtime, host-configuration, and authorization capability gates with structured unsupported, disabled, and not-found results.
- Add a reusable host-owned attributes, Widget Extension, adapter, and accessibility example.

# 0.1.9

- Extend the User Notifications fallback chain to ten 30-second follow-up requests so the full-capacity chain reaches five minutes after the primary request.

# 0.1.8

- Request Time Sensitive notification authorization on supported iOS versions and mark alarm notifications with the Time Sensitive interruption level.
- Report granular notification authorization, alert, sound, and Time Sensitive settings through readiness results.
- Open the notification-specific settings screen for notification delivery limitations.

# 0.1.7

- Add optional AlarmKit scheduling with native Stop and Snooze state reconciliation.
- Prepare complete recording and tone audio for system playback from `Library/Sounds`.
- Report system playback ownership and prevent a second native player from starting during AlarmKit alerts.
- Keep generated sounds while alarms need them, and remove unreferenced sounds after confirmed state changes.

# 0.1.6

- Preserve Flutter lifecycle-provider conformance when wrapping Flutter's notification delegate, which prevents Firebase Messaging from replacing the proxy and recursively forwarding foreground notifications.

# 0.1.5

- Route warm-alarm notification callbacks through a forwarding notification center delegate, while preserving unrelated callbacks for the delegate that was installed first.
- Keep an ordered weak chain for repeated plugin registrations so Flutter engines can stop in any order without disconnecting the remaining alarm or unrelated notification callbacks.
- Complete malformed warm-alarm callbacks without blocking the system completion handler.

# 0.1.4

- Handle alarm notification responses from scene connection options. This lets a terminated scene-based app emit the alarm event when the user taps the notification.

# 0.1.3

- Preserve alarm events that arrive before the app registers its first Dart listener. This lets a cold-start notification tap reach the app instead of being dropped during startup.

# 0.1.2

- Own the fallback notification chain. Each alarm now registers a finite chain of follow-up requests behind its primary notification, and the plugin keeps that chain's whole lifecycle (registration, replacement, suppression, and teardown) in one place instead of leaving stray requests behind after a dismissal, a snooze, or a recurrence stop.
- Budget the 64 pending-request limit before scheduling. The plugin counts every pending request for the app, keeps all primary and per-weekday requests, and adds the longest fallback prefix that still fits. The schedule result carries a warning when a fallback is omitted, and scheduling fails without replacing the prior schedule when the primary or weekday requests themselves do not fit. A configured kill warning reserves one slot, and enabling it fails when no slot is free.
- Reject notification actions that no longer belong to the alarm they arrive for. Every request now carries the occurrence and generation it was registered under, so a stop or snooze tapped against an occurrence that was already replaced, canceled, or superseded no longer mutates the schedule that took its place. A delayed snooze action for an occurrence that is still current is still honoured.
- Persist a recurring alarm's wall-clock hour and minute, and migrate an existing schedule that predates the field by reading it back from its own pending `UNCalendarNotificationTrigger`. Recovery used to derive the time from the recomputed fire date, which drifted the series across a date line or after an expired snooze.
- Restore the snooze chain when registration fails partway. A snooze intent is persisted before its requests are registered and rolled back asynchronously when registration cannot complete, so a failed snooze no longer leaves the alarm without either its snooze or its original fallback coverage. Recurrence actions remain available while a snooze is active.
- Complete notification and snooze actions on the platform thread, and dispatch pending-limit failures on the main thread, so replies no longer cross threads on their way back to Dart.
- Serialize every notification mutation through one queue. Foreground delivery validation, fallback audio, and dismissal now run in a defined order instead of racing each other.

# 0.1.1

- Add notification authorization and notification-settings remediation.

# 0.1.0+1

- Initial release of this plugin.
