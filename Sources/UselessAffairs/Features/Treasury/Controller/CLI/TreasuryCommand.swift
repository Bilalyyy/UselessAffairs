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
        if !entries.reservations.isEmpty { context.console.print("Research reservations") }
        for entry in entries.reservations {
            let action = "\(entry.phase.rawValue) / \(entry.resource.rawValue)"
            context.console.print("\(entry.number)  \(entry.recordedAt.ISO8601Format())  \(action)  \(ministerialAmount(entry.amount))")
        }
        if !entries.charges.isEmpty { context.console.print("Civic services") }
        for charge in entries.charges {
            let action = "\(charge.service.rawValue) × \(charge.units)"
            context.console.print("\(charge.recordedAt.ISO8601Format())  \(action)  \(ministerialAmount(charge.amount))")
        }
        let expenditure = CaseExpenditure(entries)
        context.console.print("Case statement")
        if let amount = expenditure.refinement {
            context.console.print("Reserve refinement      \(ministerialAmount(amount))")
        }
        if let amount = expenditure.selection {
            context.console.print("Preliminary assessment  \(ministerialAmount(amount))")
        }
        if let amount = expenditure.consultation {
            context.console.print("Public consultation     \(ministerialAmount(amount))")
        }
        if let amount = expenditure.investigation {
            context.console.print("Investigation           \(ministerialAmount(amount))")
        }
        if let amount = expenditure.parliament {
            context.console.print("Parliamentary debate    \(ministerialAmount(amount))")
        }
        if let amount = expenditure.publication {
            context.console.print("Official publication    \(ministerialAmount(amount))")
        }
        context.console.print("Recorded commitments    \(ministerialAmount(expenditure.total))")
    }
}
