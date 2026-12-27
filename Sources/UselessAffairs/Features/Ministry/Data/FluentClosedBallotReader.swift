import Fluent
import Foundation

struct FluentClosedBallotReader: ClosedBallotReader {
    let database: any Database

    func result(day: Int, at date: Date) async throws -> ClosedBallot? {
        // The directory needs neither signing keys nor participation records.
        guard let poll = try await ConsultationRecord.query(on: database)
            .field(\.$poll).filter(\.$id == day).first()?.poll,
            poll.day == day, let report = poll.report(at: date.timeIntervalSince1970) else {
            return nil
        }
        return ClosedBallot(matters: poll.options.count, accepted: report.accepted)
    }
}
