import Testing
@testable import MailCore

struct StemsTests {
    @Test func aStemCountsAtTheStartOfAWordOnly() {
        let stems = Stems("termin|due|no later")
        #expect(stems.begin(in: "ostatni termin") && stems.begin(in: "(due: 14") && stems.begin(in: "pay no later than"))
        #expect(!stems.begin(in: "residue subtermin") && !stems.begin(in: "") && !stems.begin(in: "no late") && !stems.begin(in: "du"))
    }
}
