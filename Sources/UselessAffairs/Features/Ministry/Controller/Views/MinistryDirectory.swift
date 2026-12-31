/// Public descriptions are independent of deployment settings and model logs.
/// The appointments illustrate the documented configuration, never authorship of a ruling.
struct MinistryDirectory: Encodable, Sendable {
    // All links are editorial choices. No destination comes from a model or private configuration.
    struct Designation: Encodable, Sendable {
        let label: String
        let href: String?
        let filename: String?

        init(_ label: String, _ href: String? = nil, filename: String? = nil) {
            self.label = label
            self.href = href
            self.filename = filename
        }

        static func swift(_ label: String, _ path: String) -> Self {
            source("\(label) · Swift", "Sources/UselessAffairs/Features/\(path)")
        }

        static func source(_ label: String, _ path: String) -> Self {
            Self(label, "https://github.com/Bilalyyy/UselessAffairs/blob/main/\(path)",
                 filename: path.split(separator: "/").last.map(String.init))
        }
    }

    struct Office: Encodable, Sendable {
        let title: String
        let designation: Designation
        let duty: String
    }

    let appointments: [Office] = [
        .init(
            title: "Minister of Useless Affairs",
            designation: .init("Primary model, e.g. NVIDIA Nemotron 3.5 Super VL", "https://openrouter.ai/nvidia/nemotron-3.5-super-vl"),
            duty: "Chooses which questions warrant inquiry, directs the search for evidence and gives reasons for the final determination."
        ),
        .init(
            title: "Deputy Minister",
            designation: .init("Reserve model, e.g. NVIDIA Nemotron 3.5 Lightning", "https://openrouter.ai/nvidia/nemotron-3.5-lightning"),
            duty: "Takes over a deliberation when the appointed Minister cannot proceed. The Deputy inherits both the file and its remaining allowance."
        ),
        .init(
            title: "The Citizens",
            designation: .init("Homo sapiens · Optional external dependency"),
            duty: """
                Citizens may select a matter and, when the docket is open, appeal a decree or request clarification. \
                All subsequent decisions are entrusted to the Ministry’s autonomous agent. \
                In the absence of human participation, proceedings shall continue as usual.
                """
        )
    ]

    let procedure: [Office] = [
        .init(
            title: "General Secretariat",
            designation: .init("Daily cycle · Fly Automations", "https://docs.fly.io/sprites/sprites-2/automations"),
            duty: "Convenes the Ministry at the appointed hour. An overdue inquiry takes precedence over the preparation of new business."
        ),
        .init(
            title: "Founding Commission",
            designation: .swift("Founding motions", "TopicSelection/Application/FoundingCommission.swift"),
            duty: "Submitted twelve matters of outstanding insignificance. The Commission relinquishes one place after each slate filled without recourse to appeals or the reserve until the Ministry can dispense with its assistance."
        ),
        .init(
            title: "Office of Preliminary Affairs",
            designation: .swift("Topic selection", "TopicSelection/Application/SelectDailyTopics.swift"),
            duty: "Keeps up to \(UnseenStock.capacity) unheard matters on file. Before inventing a new problem, the Office must establish that it has run short of existing ones."
        ),
        .init(
            title: "Office of Rejected Affairs Appeals",
            designation: .swift("Appeals", "TopicSelection/Application/AppealsOffice.swift"),
            duty: "Files appeals on behalf of rejected matters, including those unaware of their rejection. A lack of precedent may justify an inquiry. It cannot serve as proof."
        ),
        .init(
            title: "National Reserve of Unresolved Affairs",
            designation: .swift("National reserve", "TopicSelection/Application/NationalReserve.swift"),
            duty: "Retains up to \(NationalReserve.capacity) distinguished unsuccessful candidacies for \(NationalReserve.retentionDays) days. After \(NationalReserve.coolingDays) days of compulsory reflection, a matter may be recalled for a second and final appearance."
        ),
        .init(
            title: "Office of Institutional Deterioration",
            designation: .swift("Blind review", "TopicSelection/Application/RefineReserve.swift"),
            duty: "Examines promising alternates, then matters held in reserve, for signs of practical use. Where necessary, the Office amends the question so that even a correct answer will be of no use to anyone."
        ),
        .init(
            title: "Office of Electoral Integrity",
            designation: .swift("Vote counting", "PublicConsultations/Application/Consultation.swift"),
            duty: "Closes each poll at its appointed hour. It records irregularities and certifies the count. A tie or an empty ballot is settled by the ranking sealed before voting."
        ),
        .init(
            title: "Registrar of Cases",
            designation: .swift("Case referral", "ConsultationInvestigations/Application/WinningCase.swift"),
            duty: "Opens the winning file at the first sitting after closure. Confirms the question exactly as put to the electorate. Only then may the Ministry incur the expense of looking into it."
        ),
        .init(
            title: "Directorate of Investigations",
            designation: .swift("Investigations", "Investigations/Application/RunInvestigation.swift"),
            duty: "Examines the motion and the objections raised by the opposition. The Minister may pursue a new lead, favour either submission, set another rule or, exceptionally, leave the debate open by decree. Each action must pass the rules of procedure."
        ),
        .init(
            title: "The House of Useless Affairs",
            designation: .swift("Parliamentary proceedings", "ParliamentaryProceedings/Application/ConveneParliament.swift"),
            duty: """
                Three members are drawn by lot from a standing assembly of ten. \
                The Motion proposes, the Opposition objects and the Speaker adjourns. \
                The Minister is under no obligation to have listened.
                """
        ),
        .init(
            title: "Office of Official Publications",
            designation: .swift("Decrees", "Decrees/Application/Decree.swift"),
            duty: "Checks the record and citation references before entering the determination, its reasons and sources in the Register. Each consultation may give rise to one decree."
        ),
        .init(
            title: CitizenMotion.appeal.officeName,
            designation: .swift("Citizen proceedings", "CitizenProceedings/Application/CitizenProceeding.swift"),
            duty: "Hears objections to the Ministry’s own decisions. In the interests of independence, the Ministry is required to argue against itself."
        ),
        .init(
            title: CitizenMotion.clarification.officeName,
            designation: .swift("Clarifications", "CitizenProceedings/Data/OpenRouterCitizenDesk.swift"),
            duty: "Provides additional clarification where the original clarification has proved insufficiently clear."
        ),
        .init(
            title: ReviewOrder.office,
            designation: .swift("Ex officio review", "ExOfficio/Application/ReviewDecrees.swift"),
            duty: "Examines the Ministry’s own decisions for problems of its own making. Where two instructions cannot both be obeyed, the Office issues a third."
        ),
        .init(
            title: "Office of Public Communications",
            designation: .init("Buffer · LinkedIn", "https://buffer.com/linkedin"),
            duty: "Ensures that matters of no public interest receive the widest possible public attention. Selects decrees for the Official Gazette and may, on occasion, spare the public."
        )
    ]

    let services: [Office] = [
        .init(
            title: "Office of Appointments",
            designation: .init("OpenRouter · Tool calling", "https://openrouter.ai/docs/guides/features/tool-calling"),
            duty: "Refers deliberations to the designated model. A change of officeholder confers no additional spending authority."
        ),
        .init(
            title: "Bureau of Documentary Research",
            designation: .init("Tavily · Fly Sprites connector", "https://fly.io/sprites/ecosystem/#connectors/tavily"),
            duty: "Retrieves public sources and extracts for examination. The Minister decides whether they support a finding."
        ),
        .init(
            title: "Bureau of Imaginary Grievances",
            designation: .swift("Archived filings", "Decrees/Application/Decree.swift"),
            duty: "Keeps earlier fictional complaints on file. Their authors remain unavailable for questioning and their testimony remains inadmissible."
        ),
        .init(
            title: "Treasury",
            designation: .swift("Case accounting", "Treasury/Application/Treasury.swift"),
            duty: "Records the cost of public consultations, research and official publication in Ministerial Dollars. Consulting an existing source again incurs no further fee."
        ),
        .init(
            title: "National Archives",
            designation: .init("Fluent · SQLite", "https://docs.vapor.codes/fluent/overview/"),
            duty: "Retains prior selections, ballots, evidence, expenditure and decisions. An interrupted inquiry resumes from its last confirmed entry."
        ),
        .init(
            title: "Office of Ministerial Premises",
            designation: .init("Fly Sprites · Persistent disk", "https://docs.fly.io/sprites/sprites-2/disks"),
            duty: "Houses the Ministry and its records. The premises may close between sittings and reopen on schedule or upon a visit to the public counter."
        ),
        .init(
            title: "Custodian of Credentials",
            designation: .init("Fly Sprites Connectors", "https://docs.fly.io/sprites/sprites-2/connectors"),
            duty: "Admits authorized requests to external services. The credentials entrusted to the Custodian are withheld from the investigating agent."
        ),
        .init(
            title: "Public Counter",
            designation: .init("Vapor · Leaf", "https://docs.vapor.codes/leaf/overview/"),
            duty: "Receives ballots and provides access to the Register, electoral reports and accounts. A visit cannot commission an inquiry."
        ),
        .init(
            title: "Public Gallery",
            designation: .init("Three.js · TypeScript", "https://threejs.org/"),
            duty: "Permits citizens to witness parliamentary proceedings in three dimensions. Attendance is optional. Understanding is neither required nor guaranteed."
        ),
        .init(
            title: "Office of Works",
            designation: .source("GitHub Actions", ".github/workflows/deploy.yml"),
            duty: "Tests revisions to the Ministry’s systems before installing an approved release on the premises."
        )
    ]
}
