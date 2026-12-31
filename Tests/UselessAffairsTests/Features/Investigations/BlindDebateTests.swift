import Testing
@testable import UselessAffairs

struct BlindDebateTests {
    private let hearing = BlindDebate(
        arguments: Debate(thesis: "A calendar entry suffices.", antithesis: "Attendance is required."),
        motionFirst: false
    )

    @Test func ordinaryWordsAndLettersKeepTheirMeaning() {
        let text = "A and B may position a chair between Room A and Room B. The position above is valid."
        #expect(hearing.publicText(text) == text)
        #expect(!BlindDebate.containsLabel(text))
    }

    @Test func explicitReferencesFollowTheDraw() {
        #expect(hearing.publicText("POSITION   B prevails over position A.") == "The motion prevails over the opposition.")
        #expect(hearing.publicText("Argument A disputes Brief B.") == "The opposition disputes the motion.")
        #expect(hearing.publicText("Position B’s claim stands.") == "The motion’s claim stands.")
        #expect(hearing.publicText("Consider Position “A” (or Position B).") == "Consider the opposition (or the motion).")
    }

    @Test func theJournalRejectsUnresolvedLabelsInEveryPublicParagraph() throws {
        var seed = try QuestionSnapshot.make(question: "Can a meeting occupy two rooms?", observations: [])
        seed.ballotOnly = true
        seed.webEnabled = true
        let assessment = QuestionAssessment(verdict: .admit, reason: "Filed.", tools: [.searchWeb])
        let intake = InvestigationProgress(steps: [.assessed(assessment, hasObservations: false)])
        let exposed = BlindDebate(arguments: Debate(thesis: "Position A is sound.", antithesis: "No entry exists."))
        #expect(intake.evidenceIssue(for: .debated(exposed), investigation: seed) == .privateLabel)
        let ready = InvestigationProgress(steps: intake.steps + [.debated(hearing)])
        for index in 0..<3 {
            var text = ["The meeting is cancelled.", "The room is empty.", "A calendar cannot attend."]
            text[index] = "Position B would require attendance."
            let step = InvestigationStep.cited(WebFinding(
                summary: text[0], citations: [], reason: text[1], position: .alternative, reply: text[2]
            ))
            #expect(ready.evidenceIssue(for: step, investigation: seed) == .privateLabel)
            #expect(!ready.canAdvance(to: .init(steps: ready.steps + [step]), for: seed))
        }
    }
}
