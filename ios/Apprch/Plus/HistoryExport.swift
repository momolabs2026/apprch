import Foundation
import CoreTransferable
import UniformTypeIdentifiers

/// A task's logs as CSV (Apprch Plus).
struct HistoryExport: Transferable {
    let filename: String
    let text: String

    static func csv(task: Trigger, events: [TriggerEvent], names: [String: String]) -> HistoryExport {
        let formatter = ISO8601DateFormatter()
        var lines = ["date,task,logged_by"]
        for event in events.sorted(by: { $0.date < $1.date }) {
            let who = names[event.loggedByUid] ?? "Someone"
            lines.append([formatter.string(from: event.date), task.name, who].map(escape).joined(separator: ","))
        }
        return HistoryExport(filename: "\(task.name) history.csv", text: lines.joined(separator: "\n"))
    }

    private static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { export in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(export.filename)
            try export.text.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
