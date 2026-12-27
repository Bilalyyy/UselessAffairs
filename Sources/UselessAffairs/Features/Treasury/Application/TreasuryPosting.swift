/// A commitment spends one numbered slot in the UTC day's shared quota.
struct TreasuryPosting: Sendable {
    let investigationID: String
    let phase: ExpenditurePhase
    let resource: TreasuryResource
    let slot: Int
}
