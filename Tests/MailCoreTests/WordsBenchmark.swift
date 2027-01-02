import Foundation
import Testing
@testable import MailCore

/// What judging one mail costs. Opt in like the other benchmark.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["BENCH"] != nil))
struct WordsBenchmark {
    @Test func timings() {
        let letter = String(repeating: "Cześć, w załączniku zestawienie za ostatni okres i proszę o uwagi do punktu 3 na stronie 12. Your order of 14 items will be handled by our team in Berlin, bis dahin wird alles geprüft. ", count: 60)
        func time(_ name: String, _ work: () -> Void) {
            work()
            let start = Date()
            for _ in 0..<20 { work() }
            print("BENCH words \(name) \(String(format: "%.2f", -start.timeIntervalSinceNow * 1000 / 20)) ms")
        }
        let now = Date()
        time("due, machine") { _ = DueDate.find(in: letter, sent: now, person: false) }
        time("due, person") { _ = DueDate.find(in: letter, sent: now, person: true) }
        time("promise") { _ = Promise.find(in: letter, sent: now) }
        let own = Asking.own(letter)
        time("own") { _ = Asking.own(letter) }
        time("promise, when there is none") { if Promise.may(own) { _ = Promise.find(in: letter, sent: now) } }
        time("settled") { _ = Asking.settled(own) }
        time("asks") { _ = Asking.asks(own) }
        for (name, expression) in DueDate.expressions {
            let folded = Folding.fold(String(letter.prefix(12_000)))
            time("  " + name) { _ = expression.matches(in: folded, range: NSRange(folded.startIndex..., in: folded)) }
        }
    }
}
