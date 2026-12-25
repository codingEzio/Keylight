import Foundation

@main struct CalculatorSmoke {
    static func expect(_ input: String, _ expected: String, file: StaticString = #file, line: UInt = #line) {
        guard let result = Calculator.evaluate(input) else {
            fatalError("Expected \(expected) for '\(input)', got nil (\(file):\(line))")
        }
        switch result {
        case .value(_, let answer):
            guard answer == expected else {
                fatalError("Expected \(expected) for '\(input)', got \(answer) (\(file):\(line))")
            }
        case .divisionByZero:
            fatalError("Expected \(expected) for '\(input)', got divisionByZero (\(file):\(line))")
        }
    }

    static func expectNil(_ input: String, file: StaticString = #file, line: UInt = #line) {
        if let result = Calculator.evaluate(input) {
            fatalError("Expected nil for '\(input)', got \(result) (\(file):\(line))")
        }
    }

    static func expectDivZero(_ input: String, file: StaticString = #file, line: UInt = #line) {
        guard case .divisionByZero = Calculator.evaluate(input) else {
            fatalError("Expected divisionByZero for '\(input)', got \(String(describing: Calculator.evaluate(input))) (\(file):\(line))")
        }
    }

    static func main() {
        // Addition
        expect("1 + 1", "2")
        expect("1＋1", "2")
        expect("0.1 + 0.2", "0.3")
        expect(".5 + .5", "1")

        // Subtraction & dashes (short, minus sign, en dash, em dash, figure dash, horizontal bar, fullwidth)
        expect("5 - 3", "2")
        expect("5 − 3", "2")
        expect("5 – 3", "2")
        expect("5 — 3", "2")
        expect("5 ‒ 3", "2")
        expect("5 ― 3", "2")
        expect("5 － 3", "2")
        expect("2-3-4", "-5")
        expect("-5 + 3", "-2")
        expect("10 * -2", "-20")

        // Multiplication
        expect("1x1", "1")
        expect("3 x 4", "12")
        expect("3X4", "12")
        expect("3ｘ4", "12")
        expect("3Ｘ4", "12")
        expect("3 * 4", "12")
        expect("3 × 4", "12")
        expect("3 · 4", "12")
        expect("3 ∙ 4", "12")
        expect("3 ⋅ 4", "12")
        expect("3 ＊ 4", "12")
        expect("(1+2)x3", "9")
        expect("2x(3+4)", "14")

        // Division
        expect("10 / 4", "2.5")
        expect("10 ÷ 4", "2.5")
        expect("10 ／ 4", "2.5")
        expect("10 ⁄ 4", "2.5")
        expect("10/2/5", "1")
        expectDivZero("1 / 0")
        expectDivZero("1 ÷ 0")
        expectDivZero("1 / (2 - 2)")

        // Precedence & parentheses
        expect("1 + 2 * 3", "7")
        expect("(1 + 2) * 3", "9")
        expect("（1 + 2） × 3", "9")
        expect("10 - 2 * (3 + 1)", "2")

        // Non-expressions must stay nil so normal search is untouched
        expectNil("")
        expectNil("42")
        expectNil("2026")
        expectNil("-5")
        expectNil("vox")
        expectNil("xcode")
        expectNil("hex")
        expectNil("x")
        expectNil("1+")
        expectNil("1x")
        expectNil("*2")
        expectNil("(1+2")
        expectNil("12:30")
        expectNil("1@1")

        // AppScanner source classification & extra folder discovery
        let home = "/Users/example"
        assert(AppScanner.classifySource(resolvedPath: "/Applications/Safari.app", isParallels: false, home: home) == .common)
        assert(AppScanner.classifySource(resolvedPath: "/System/Applications/Notes.app", isParallels: false, home: home) == .common)
        assert(AppScanner.classifySource(resolvedPath: "\(home)/Applications/MyTool.app", isParallels: false, home: home) == .common)
        assert(AppScanner.classifySource(resolvedPath: "/System/Library/CoreServices/Applications/Keychain Access.app", isParallels: false, home: home) == .external(label: "CoreServices"))
        assert(AppScanner.classifySource(resolvedPath: "\(home)/Downloads/Portable.app", isParallels: false, home: home) == .external(label: "Downloads"))
        assert(AppScanner.classifySource(resolvedPath: "\(home)/Applications (Parallels)/vm/win.app", isParallels: true, home: home) == .parallels)
        assert(AppScanner.classifySource(resolvedPath: "\(home)/.mytool/my-agent/apps/desktop/release/mac-arm64/MyTool.app", isParallels: false, home: home) == .external(label: "my-agent"))

        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("keylight-scan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try! FileManager.default.createDirectory(at: tmp.appendingPathComponent("Downloads/Demo.app/Contents"), withIntermediateDirectories: true)
        let extra = AppScanner.discoverExtraFolders(current: [], home: tmp.path)
        assert(extra.contains(where: { $0.label == "Downloads" }))

        print("PASS: calculator operators, dashes, precision, div-by-zero, non-expressions, app source badges, extra folder discovery")
    }
}
