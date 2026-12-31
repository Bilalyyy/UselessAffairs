import Fluent
import FluentSQLiteDriver
import Foundation

/// Freeze a single, narrowly scoped dossier before either side is heard.
struct ParliamentaryDossier {
    let database: any Database

    func read(day: Int, at time: TimeInterval) async throws -> DebateMatter? {
        guard let poll = try await ConsultationRecord.query(on: database).field(\.$poll)
            .filter(\.$id == day).first()?.poll, poll.day == day,
              let report = poll.report(at: time) else { return nil }
        let winner = report.winner
        guard let positions = try await positions(day: day, question: winner.question),
              positions.issue(for: winner.question) == nil,
              !BlindDebate.containsLabel(positions.thesis), !BlindDebate.containsLabel(positions.antithesis)
        else { return nil }
        var sources = try await receipts(day: day, question: winner.question)
        if sources.isEmpty,
           let edition = try await TopicRecord.query(on: database).field(\.$edition)
            .filter(\.$id == day).first()?.edition,
           edition.day == day, edition.topic(for: winner.id)?.question == winner.question,
           case .verified(let evidence) = edition.screening(for: winner.id) {
            sources = evidence.sources
        }
        var seen = Set<String>()
        let excerpts = sources.filter { $0.isValid && seen.insert($0.url).inserted }.prefix(4).map(\.excerpt)
        let recent = try await FluentPublishedDecreeReader(database: database).latest(limit: 24)
        return DebateMatter(
            day: day, question: winner.question, positions: positions, acceptedVotes: report.accepted,
            winningVotes: poll.counts[winner.id, default: 0], selectionReason: report.reason,
            fictionalExhibit: winner.fictionalExhibit, excerpts: excerpts,
            precedent: DebateMatter.precedent(for: winner.question, among: recent)
        )
    }

    // Use the same canonical pair as the decree. SQLite projects only the two
    // arguments, excluding the blind draw, deliberation and sealed verdict.
    private func positions(day: Int, question: String) async throws -> Debate? {
        guard let sql = database as? any SQLDatabase else { return nil }
        let identifier = Investigation.id(forConsultation: day)
        return try await sql.raw("""
            WITH dossier AS (
                SELECT COALESCE(
                    json_extract(snapshot, '$.debate'),
                    (SELECT json_extract(step.value, '$.debated._0.arguments')
                     FROM json_each(progress, '$.steps') AS step
                     WHERE json_type(step.value, '$.debated') = 'object'
                     ORDER BY step.key LIMIT 1)
                ) AS briefs
                FROM \(ident: InvestigationRecord.schema)
                WHERE id = \(bind: identifier) AND json_extract(snapshot, '$.question') = \(bind: question)
            )
            SELECT json_extract(briefs, '$.thesis') AS thesis,
                   json_extract(briefs, '$.antithesis') AS antithesis
            FROM dossier
            WHERE json_type(briefs, '$.thesis') = 'text' AND json_type(briefs, '$.antithesis') = 'text'
            """).first(decoding: Debate.self)
    }

    // Fluent would decode the entire journal to read the search receipts.
    private func receipts(day: Int, question: String) async throws -> [SearchSource] {
        guard let sql = database as? any SQLDatabase else { return [] }
        let identifier = Investigation.id(forConsultation: day)
        return try await sql.raw("""
            SELECT json_extract(source.value, '$.url') AS url,
                   json_extract(source.value, '$.excerpt') AS excerpt
            FROM \(ident: InvestigationRecord.schema) AS dossier,
                 json_each(dossier.progress, '$.steps') AS step,
                 json_each(step.value, '$.received._0.sources') AS source
            WHERE dossier.id = \(bind: identifier)
              AND json_extract(dossier.snapshot, '$.question') = \(bind: question)
            ORDER BY step.key DESC, source.key
            LIMIT 16
            """).all(decoding: SearchSource.self)
    }
}
