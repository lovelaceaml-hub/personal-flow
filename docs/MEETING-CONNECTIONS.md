# Meeting connections

## Calendar and reminders

In Hub Settings, open Meeting connections and enable Calendar or Reminders separately. Upcoming event notices are a separate opt-in, five minutes before the event while the app is running. macOS asks for full read access because EventKit requires it for these reads. Personal Flow displays events in the next seven days and incomplete reminders from accounts already configured in macOS. Configure iCloud, Google or Outlook in macOS Internet Accounts if needed. Personal Flow does not connect to providers or modify calendar items.

Disconnect stops reads and clears the displayed items. To remove the operating system permission, open System Settings > Privacy & Security > Calendars or Reminders and disable Personal Flow. Refresh rereads only enabled sources.

With Calendar enabled, select **Notify before meetings** to opt into local notifications. Personal Flow asks for notification permission separately. While the Mac app is running, it checks the next fifteen minutes for timed events and gives one notice per occurrence, approximately five minutes before the start. The home row opens Meetings with the event title as a suggestion. Recording remains a separate manual action. Turn off meeting reminders or disconnect Calendar to stop detection and clear the row.

## Local MCP

In Hub Settings, choose a meeting and select Share selected meeting. Each action creates a separate local transcript snapshot for the active profile. The MCP process can read only these snapshots. Dictation history, other profiles and unshared meetings are outside its interface. Changes to a meeting require sharing it again to refresh the snapshot. Revoke removes the snapshot immediately. A client may retain content it already read.

Copy MCP setup copies a configuration containing the installed executable path and profile UUID. Add the personal-flow entry to your client's MCP server configuration using that client's instructions. The executable uses standard input and output and opens no network listener. It supports list_meetings, search_meetings and read_meeting. Every local client configured for the same profile can read the same shared copies. The profile UUID is a selector. It provides no authentication. Do not expose the executable or its snapshot directory to untrusted local processes.

The app bundle must include Contents/MacOS/PersonalFlowMCP. The Mac app needs NSCalendarsFullAccessUsageDescription and NSRemindersFullAccessUsageDescription in Info.plist. A sandboxed build also needs the applicable calendar entitlement and shared container design; the current file locations assume the non-sandboxed Mac app.
