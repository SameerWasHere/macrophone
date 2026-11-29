import CloudKit
import MacrophoneKit
import UserNotifications

/// The alert that came through iCloud while Macrophone was closed (Nov 6 2026). Apple's push
/// carries only the headline and the window's title; this fetches the record the Mac wrote — the
/// line under the headline and a picture of the window (`CloudAlertRecord`) — fills the
/// notification in the same way the app does while it's open (`AlertNotification`) and takes the
/// window's older alert off the Lock Screen. The Mac clears the record with its next alert.
final class NotificationService: UNNotificationServiceExtension {
    private var handler: ((UNNotificationContent) -> Void)?
    private var content: UNMutableNotificationContent?
    private var work: Task<Void, Never>?

    static let container = "iCloud.com.sameer.macrophone"

    override func didReceive(_ request: UNNotificationRequest, withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void) {
        handler = contentHandler
        let content = (request.content.mutableCopy() as? UNMutableNotificationContent) ?? UNMutableNotificationContent()
        self.content = content
        let note = CKNotification(fromRemoteNotificationDictionary: request.content.userInfo)
        guard note is CKRecordZoneNotification || note is CKQueryNotification else {
            contentHandler(content)
            return
        }
        work = Task {
            let db = CKContainer(identifier: Self.container).privateCloudDatabase
            // The push says only that the Alerts zone changed: take what's in it (one record per
            // window, a handful at most) and show the newest.
            let zoneID = CKRecordZone.ID(zoneName: AlertAnswers.zone, ownerName: CKCurrentUserDefaultName)
            var alerts: [(CKRecord.ID, MacAlert)] = []
            if let changes = try? await db.recordZoneChanges(inZoneWith: zoneID, since: nil) {
                for (id, result) in changes.modificationResultsByID {
                    guard id.recordName.hasPrefix(CloudAlertRecord.namePrefix), let record = try? result.get().record,
                          let alert = CloudAlertRecord.alert(line: record["line"] as? String, window: record["window"] as? String,
                                                             ref: record["ref"] as? String, payload: record["promptID"] as? String) else { continue }
                    alerts.append((id, alert))
                }
            }
            // Show the newest. It is NOT deleted here (Nov 29 2026): a zone subscription pushes for
            // every change, deletions too, so each delete came back as a second, empty alert —
            // "Something on your Mac needs you" — after every real one. The Mac clears the older
            // records in the same write as the next alert, which makes one push, not two.
            if let (_, alert) = alerts.max(by: { $0.1.at < $1.1.at }) {
                await AlertNotification.prepare(content, with: alert)
                await AlertNotification.removeOlder(window: MacAlert.windowKey(alert.ref))
            } else {
                content.title = "Your Mac"
            }
            self.finish()
        }
    }

    /// Out of time: what's there goes (the headline and the window's title, at least).
    override func serviceExtensionTimeWillExpire() {
        work?.cancel()
        finish()
    }

    private func finish() {
        guard let handler, let content else { return }
        self.handler = nil
        handler(content)
    }
}
