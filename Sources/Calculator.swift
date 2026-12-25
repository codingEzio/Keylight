import Foundation

/// Safe, zero-crash arithmetic evaluator for launcher queries.
/// Uses `Decimal` so results like `0.1 + 0.2` render cleanly as `0.3`.
enum Calculator {
    enum Evaluation: Equatable {
        case value(expression: String, answer: String)
        case divisionByZero(expression: String)
    }

    private enum Token: Equatable {
        case number(Decimal)
        case plus
        case minus
        case multiply
        case divide
        case leftParen
        case rightParen
    }

    /// Evaluates `input` when it looks like a complete arithmetic expression
    /// containing at least one binary operator. Returns `nil` for ordinary text,
    /// bare numbers, or incomplete expressions.
    static func evaluate(_ input: String) -> Evaluation? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 256 else { return nil }
        guard let (tokens, hasBinaryOperator) = tokenize(trimmed), hasBinaryOperator else {
            return nil
        }

        var parser = Parser(tokens: tokens)
        guard let result = parser.parseExpression(), parser.isAtEnd else {
            return nil
        }

        let displayExpression = normalizedDisplay(trimmed)
        if parser.hitDivisionByZero {
            return .divisionByZero(expression: displayExpression)
        }
        guard !result.isNaN else { return nil }
        return .value(expression: displayExpression, answer: format(result))
    }

    private static let plusChars: Set<Character> = ["+", "＋"]
    private static let minusChars: Set<Character> = [
        "-",       // hyphen-minus
        "\u{2212}", // minus sign (−)
        "\u{2013}", // en dash (–)
        "\u{2014}", // em dash (—)
        "\u{2012}", // figure dash (‒)
        "\u{2015}", // horizontal bar (―)
        "\u{FF0D}", // fullwidth hyphen-minus (－)
    ]
    private static let multiplyChars: Set<Character> = [
        "*",
        "\u{00D7}", // multiplication sign (×)
        "\u{00B7}", // middle dot (·)
        "\u{2219}", // bullet operator (∙)
        "\u{22C5}", // dot operator (⋅)
        "\u{FF0A}", // fullwidth asterisk (＊)
    ]
    private static let letterMultiplyChars: Set<Character> = ["x", "X", "ｘ", "Ｘ"]
    private static let divideChars: Set<Character> = [
        "/",
        "\u{00F7}", // division sign (÷)
        "\u{FF0F}", // fullwidth solidus (／)
        "\u{2044}", // fraction slash (⁄)
    ]
    private static let leftParenChars: Set<Character> = ["(", "（"]
    private static let rightParenChars: Set<Character> = [")", "）"]
    private static let decimalChars: Set<Character> = [".", "．"]

    private static func normalizedDisplay(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count)
        for ch in raw {
            if plusChars.contains(ch) {
                out.append("+")
            } else if minusChars.contains(ch) {
                out.append("−")
            } else if multiplyChars.contains(ch) || letterMultiplyChars.contains(ch) {
                out.append("×")
            } else if divideChars.contains(ch) {
                out.append("÷")
            } else if leftParenChars.contains(ch) {
                out.append("(")
            } else if rightParenChars.contains(ch) {
                out.append(")")
            } else if decimalChars.contains(ch) {
                out.append(".")
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private static func tokenize(_ text: String) -> ([Token], Bool)? {
        let chars = Array(text)
        var tokens: [Token] = []
        var hasBinaryOperator = false
        var index = 0

        func previousAcceptsBinaryOperator() -> Bool {
            guard let last = tokens.last else { return false }
            switch last {
            case .number, .rightParen: return true
            default: return false
            }
        }

        while index < chars.count {
            let ch = chars[index]
            if ch.isWhitespace {
                index += 1
                continue
            }
            if isASCIIDigit(ch) || decimalChars.contains(ch) {
                var literal = ""
                var seenDot = false
                var digitCount = 0
                while index < chars.count {
                    let current = chars[index]
                    if isASCIIDigit(current) {
                        literal.append(current)
                        digitCount += 1
                        index += 1
                    } else if decimalChars.contains(current), !seenDot {
                        seenDot = true
                        literal.append(".")
                        index += 1
                    } else {
                        break
                    }
                }
                guard digitCount > 0, let value = Decimal(string: literal, locale: Locale(identifier: "en_US_POSIX")) else {
                    return nil
                }
                tokens.append(.number(value))
                continue
            }
            if plusChars.contains(ch) {
                if previousAcceptsBinaryOperator() { hasBinaryOperator = true }
                tokens.append(.plus)
                index += 1
            } else if minusChars.contains(ch) {
                if previousAcceptsBinaryOperator() { hasBinaryOperator = true }
                tokens.append(.minus)
                index += 1
            } else if multiplyChars.contains(ch) {
                guard previousAcceptsBinaryOperator() else { return nil }
                hasBinaryOperator = true
                tokens.append(.multiply)
                index += 1
            } else if letterMultiplyChars.contains(ch) {
                // Only treat x/X as multiplication between operands (e.g. `1x1`, `(1+2)x3`),
                // never as part of a word like `vox` or `hex`.
                guard previousAcceptsBinaryOperator() else { return nil }
                var lookahead = index + 1
                while lookahead < chars.count && chars[lookahead].isWhitespace {
                    lookahead += 1
                }
                guard lookahead < chars.count else { return nil }
                let next = chars[lookahead]
                guard isASCIIDigit(next) || decimalChars.contains(next) || leftParenChars.contains(next) || minusChars.contains(next) || plusChars.contains(next) else {
                    return nil
                }
                hasBinaryOperator = true
                tokens.append(.multiply)
                index += 1
            } else if divideChars.contains(ch) {
                guard previousAcceptsBinaryOperator() else { return nil }
                hasBinaryOperator = true
                tokens.append(.divide)
                index += 1
            } else if leftParenChars.contains(ch) {
                tokens.append(.leftParen)
                index += 1
            } else if rightParenChars.contains(ch) {
                tokens.append(.rightParen)
                index += 1
            } else {
                return nil
            }
        }

        return (tokens, hasBinaryOperator)
    }

    private static func isASCIIDigit(_ ch: Character) -> Bool {
        ch >= "0" && ch <= "9"
    }

    private static func format(_ value: Decimal) -> String {
        if value == 0 { return "0" }
        var rounded = value
        var input = value
        NSDecimalRound(&rounded, &input, 12, .plain)

        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 12
        formatter.minimumFractionDigits = 0
        if let text = formatter.string(from: NSDecimalNumber(decimal: rounded)) {
            return text == "-0" ? "0" : text
        }
        return NSDecimalNumber(decimal: rounded).stringValue
    }

    private struct Parser {
        let tokens: [Token]
        var index = 0
        var hitDivisionByZero = false
        private var depth = 0
        private static let maxDepth = 64

        var isAtEnd: Bool { index >= tokens.count }
        private var current: Token? { isAtEnd ? nil : tokens[index] }

        mutating func parseExpression() -> Decimal? {
            guard var left = parseTerm() else { return nil }
            while let token = current {
                switch token {
                case .plus:
                    index += 1
                    guard let right = parseTerm() else { return nil }
                    left = checkedOp(left, right, .add) ?? Decimal.nan
                case .minus:
                    index += 1
                    guard let right = parseTerm() else { return nil }
                    left = checkedOp(left, right, .subtract) ?? Decimal.nan
                default:
                    return left
                }
                if left.isNaN && !hitDivisionByZero { return nil }
            }
            return left
        }

        private mutating func parseTerm() -> Decimal? {
            guard var left = parseUnary() else { return nil }
            while let token = current {
                switch token {
                case .multiply:
                    index += 1
                    guard let right = parseUnary() else { return nil }
                    left = checkedOp(left, right, .multiply) ?? Decimal.nan
                case .divide:
                    index += 1
                    guard let right = parseUnary() else { return nil }
                    if right == 0 {
                        hitDivisionByZero = true
                        return Decimal.nan
                    }
                    left = checkedOp(left, right, .divide) ?? Decimal.nan
                default:
                    return left
                }
                if left.isNaN && !hitDivisionByZero { return nil }
            }
            return left
        }

        private mutating func parseUnary() -> Decimal? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= Self.maxDepth, let token = current else { return nil }
            switch token {
            case .plus:
                index += 1
                return parseUnary()
            case .minus:
                index += 1
                guard let value = parseUnary() else { return nil }
                return -value
            case .number(let value):
                index += 1
                return value
            case .leftParen:
                index += 1
                guard let value = parseExpression(), current == .rightParen else { return nil }
                index += 1
                return value
            default:
                return nil
            }
        }

        private enum Op { case add, subtract, multiply, divide }
        private func checkedOp(_ lhs: Decimal, _ rhs: Decimal, _ op: Op) -> Decimal? {
            var a = lhs
            var b = rhs
            var out = Decimal()
            let error: NSDecimalNumber.CalculationError
            switch op {
            case .add: error = NSDecimalAdd(&out, &a, &b, .plain)
            case .subtract: error = NSDecimalSubtract(&out, &a, &b, .plain)
            case .multiply: error = NSDecimalMultiply(&out, &a, &b, .plain)
            case .divide: error = NSDecimalDivide(&out, &a, &b, .plain)
            }
            switch error {
            case .noError, .lossOfPrecision: return out
            case .overflow, .underflow, .divideByZero: return nil
            @unknown default: return nil
            }
        }
    }
}
