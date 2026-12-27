import Foundation
import Vapor

struct TreasuryCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Argument(name: "investigation", help: "Investigation identifier, for example consultation-20814.")
        var investigation: String
    }

    let help = "Read the Treasury journal for one investigation."
    let reader: any TreasuryJournal

    func run(using context: CommandContext, signature: Signature) async throws {
        let entries = try await reader.journal(for: signature.investigation)
        guard !entries.isEmpty else {
            context.console.print("No commitments recorded for this investigation.")
            return
        }
        for entry in entries {
            let action = "\(entry.phase.rawValue) / \(entry.resource.rawValue)"
            context.console.print("\(entry.number)  \(entry.recordedAt.ISO8601Format())  \(action)  \(ministerialAmount(entry.amount))")
        }
        let expenditure = CaseExpenditure(entries)
        if let amount = expenditure.selection {
            context.console.print("Preliminary assessment  \(ministerialAmount(amount))")
        }
        if let amount = expenditure.investigation {
            context.console.print("Investigation           \(ministerialAmount(amount))")
        }
        context.console.print("Recorded commitments    \(ministerialAmount(expenditure.total))")
    }
}
