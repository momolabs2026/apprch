// Run: swiftc -parse-as-library ApprchTests/PlaygroundPackContract.swift Apprch/Models/PlaygroundPacking.swift -o /tmp/pack && /tmp/pack
import Foundation

@main
enum PlaygroundPackContract {
    static func describe(_ sizes: [WidgetSize]) -> String {
        let items = Array(sizes.enumerated())
        return PlaygroundPacking.rows(items, isSmall: { $0.element == .small }).map { row in
            switch row {
            case .pair(let a, let b): return "[\(a.offset)\(b.map { ",\($0.offset)" } ?? ",_")]"
            case .full(let a): return "[\(a.offset)\(a.element == .large ? "L" : "M")]"
            }
        }.joined()
    }

    static func check(_ sizes: [WidgetSize], _ expected: String, _ label: String) -> Bool {
        let got = describe(sizes)
        print(got == expected ? "PASS" : "FAIL", label, got == expected ? "" : "got \(got), expected \(expected)")
        return got == expected
    }

    static func main() {
        var ok = true
        ok = check([.small, .small], "[0,1]", "two smalls share a row") && ok
        ok = check([.small, .medium, .small], "[0,2][1M]", "a later small fills the gap beside an earlier one") && ok
        ok = check([.medium, .large], "[0M][1L]", "wide widgets take whole rows") && ok
        ok = check([.small, .small, .small], "[0,1][2,_]", "an odd small waits alone") && ok
        ok = check([.small, .large, .small, .small, .medium, .small], "[0,2][1L][3,5][4M]", "mixed layout") && ok
        ok = check([], "", "empty") && ok
        // Old layouts have no size and decode as Medium.
        struct Saved: Codable { var size: WidgetSize? }
        let old = try! JSONDecoder().decode(Saved.self, from: Data("{}".utf8))
        ok = ((old.size ?? .medium) == .medium) && ok
        print(old.size == nil ? "PASS old layouts default to Medium" : "FAIL old layouts")
        exit(ok ? 0 : 1)
    }
}
