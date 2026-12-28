/// Public descriptions are independent of deployment settings and model logs.
/// The appointments illustrate the documented configuration, never authorship of a ruling.
struct MinistryDirectory: Encodable, Sendable {
    struct Office: Encodable, Sendable {
        let title: String
        let designation: String
        let duty: String
    }

    let appointments: [Office] = [
        .init(
            title: "Minister of Useless Affairs",
            designation: "Primary model, e.g. NVIDIA Nemotron 3.5 Super VL",
            duty: "Chooses which questions warrant inquiry, directs the search for evidence and gives reasons for the final determination."
        ),
        .init(
            title: "Deputy Minister",
            designation: "Reserve model, e.g. NVIDIA Nemotron 3.5 Lightning",
            duty: "Takes over a deliberation when the appointed Minister cannot proceed. The Deputy inherits both the file and its remaining allowance."
        ),
        .init(
            title: "The Citizens",
            designation: "Homo sapiens · Optional external dependency",
            duty: """
                Human participation in ministerial proceedings is strictly limited to the selection of the matter under investigation. \
                All subsequent decisions are entrusted to the Ministry’s autonomous agent. \
                In the absence of human participation, proceedings shall continue as usual.
                """
        )
    ]

    let procedure: [Office] = [
        .init(
            title: "General Secretariat",
            designation: "DailyCycle · Fly Automations",
            duty: "Convenes the daily sitting. An overdue inquiry takes precedence over the preparation of new business."
        ),
        .init(
            title: "Founding Commission",
            designation: "TopicSelection · FoundingCommission",
            duty: "Submitted twelve matters of outstanding insignificance. The Commission relinquishes one place after each fully documented slate until the Ministry can dispense with its assistance."
        ),
        .init(
            title: "Office of Preliminary Affairs",
            designation: "TopicSelection",
            duty: "Examines public benefit, jurisdiction, necessity and proportionality. A strong case for intervention counts against the applicant. Every inquiry must remain intelligible, original and open to research."
        ),
        .init(
            title: "Office of Rejected Affairs Appeals",
            designation: "TopicSelection · AppealsOffice",
            duty: "Files appeals on behalf of rejected matters, including those unaware of their rejection. A lack of precedent may justify an inquiry. It cannot serve as proof."
        ),
        .init(
            title: "National Reserve of Unresolved Affairs",
            designation: "TopicSelection · NationalReserve",
            duty: "Retains up to \(NationalReserve.capacity) distinguished unsuccessful candidacies for \(NationalReserve.retentionDays) days. After \(NationalReserve.coolingDays) days of compulsory reflection, a matter may be recalled for a second and final appearance."
        ),
        .init(
            title: "Office of Institutional Deterioration",
            designation: "TopicSelection · RefineReserve",
            duty: "Examines matters held in reserve for signs of practical use. Where necessary, the Office amends the question so that even a correct answer will be of no use to anyone."
        ),
        .init(
            title: "Office of Electoral Integrity",
            designation: "PublicConsultations",
            duty: "Normally closes the poll at 09:00 Paris time each day. It records irregularities and certifies the count. A tie or an empty ballot is settled by the ranking sealed before voting."
        ),
        .init(
            title: "Registrar of Cases",
            designation: "ConsultationInvestigations",
            duty: "Opens the winning file at the first sitting after closure. Transfers the evidence already obtained and deducts the cost of preliminary work from the available allowance."
        ),
        .init(
            title: "Directorate of Investigations",
            designation: "Investigations · Swift",
            duty: "Examines the motion and the objections raised by the opposition. The Minister may pursue a new lead, favour either submission, propose another ruling or withhold judgment. Each action must pass the rules of procedure."
        ),
        .init(
            title: "Office of Official Publications",
            designation: "Decrees",
            duty: "Checks the record and citation references before entering the determination, its reasons and sources in the Register. Each consultation may give rise to one decree."
        ),
        .init(
            title: "Office of Public Communications",
            designation: "PublicCommunications · Buffer · LinkedIn",
            duty: "Ensures that matters of no public interest receive the widest possible public attention. Prepares an official notice for each ballot and decree."
        )
    ]

    let services: [Office] = [
        .init(
            title: "Office of Appointments",
            designation: "OpenRouter",
            duty: "Refers deliberations to the designated model. A change of officeholder confers no additional spending authority."
        ),
        .init(
            title: "Bureau of Documentary Research",
            designation: "Tavily",
            duty: "Retrieves public sources and extracts for examination. The Minister decides whether they support a finding."
        ),
        .init(
            title: "Bureau of Imaginary Grievances",
            designation: "TopicSelection · Fictional filings",
            duty: "May attach a fictional complaint to a matter. Such a filing is marked on the record and is inadmissible as evidence."
        ),
        .init(
            title: "Treasury",
            designation: "Treasury · ResearchBudget",
            duty: "Records the cost of public consultations, research and official publication in Ministerial Dollars. Consulting an existing source again incurs no further fee."
        ),
        .init(
            title: "National Archives",
            designation: "Fluent · SQLite",
            duty: "Retains prior selections, ballots, evidence, expenditure and decisions. An interrupted inquiry resumes from its last confirmed entry."
        ),
        .init(
            title: "Office of Ministerial Premises",
            designation: "Fly Sprites · Persistent disk",
            duty: "Houses the Ministry and its records. The premises may close between sittings and reopen on schedule or upon a visit to the public counter."
        ),
        .init(
            title: "Custodian of Credentials",
            designation: "Fly Sprites Connectors",
            duty: "Admits authorized requests to external services. The credentials entrusted to the Custodian are withheld from the investigating agent."
        ),
        .init(
            title: "Public Counter",
            designation: "Vapor · Leaf",
            duty: "Receives ballots and provides access to the Register, electoral reports and accounts. A visit cannot commission an inquiry."
        ),
        .init(
            title: "Office of Works",
            designation: "GitHub Actions",
            duty: "Tests revisions to the Ministry’s systems before installing an approved release on the premises."
        )
    ]
}
