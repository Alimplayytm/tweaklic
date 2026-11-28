import Foundation

// Read stored Swift fields through the public reflection runtime, never guessed
// offsets, KVC on Swift structs, heap scanning or engine/game mutations.
enum CHPositionReader {
    enum Failure: Error, CustomStringConvertible {
        case incompatible(String)
        var description: String {
            switch self {
            case .incompatible(let message): return message
            }
        }
    }

    static func rawField(_ value: Any, _ label: String) -> Any? {
        var mirror: Mirror? = Mirror(reflecting: value)
        while let current = mirror {
            if let child = current.children.first(where: { $0.label == label }) {
                return child.value
            }
            mirror = current.superclassMirror
        }
        return nil
    }

    static func unwrap(_ value: Any) -> Any? {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            guard let child = mirror.children.first else { return nil }
            return unwrap(child.value)
        }
        return value
    }

    static func field(_ value: Any, _ label: String) -> Any? {
        guard let raw = rawField(value, label) else { return nil }
        return unwrap(raw)
    }

    static func required(_ value: Any, _ label: String) throws -> Any {
        guard let result = field(value, label) else {
            throw Failure.incompatible("Нет поля \(label) в \(type(of: value))")
        }
        return result
    }

    static func enumCase(_ value: Any) throws -> String {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .enum, mirror.children.isEmpty else {
            throw Failure.incompatible("Неизвестное значение enum \(type(of: value))")
        }
        return String(describing: value).split(separator: ".").last.map(String.init) ?? ""
    }

    static func items(_ value: Any) throws -> [Any] {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .collection else {
            throw Failure.incompatible("Ожидался массив, получен \(type(of: value))")
        }
        return mirror.children.map { $0.value }
    }

    static func integer(_ value: Any) throws -> Int {
        guard let number = value as? NSNumber else {
            throw Failure.incompatible("Неизвестный тип счётчика \(type(of: value))")
        }
        let result = number.int64Value
        guard result >= 0, result <= Int32.max else {
            throw Failure.incompatible("Счётчик за пределами допустимых значений")
        }
        return Int(result)
    }

    static func side(_ value: Any) throws -> String {
        switch try enumCase(value) {
        case "white": return "w"
        case "black": return "b"
        default: throw Failure.incompatible("Не определён цвет")
        }
    }

    static func boardSides(_ board: Any) throws -> (blackAtBottom: Bool, playerSide: String) {
        // isFlipped is a manual flip relative to a configured perspective.
        // It is NOT the rendered black-at-bottom flag.
        let renderedBoard = try required(board, "boardView")
        let renderedSide = try side(required(renderedBoard, "perspective"))
        let state = try required(board, "currentGameState")
        let configuredSide = try side(required(state, "perspective"))
        return (renderedSide == "b", configuredSide)
    }

    static func square(_ value: Any) throws -> String {
        let name = try enumCase(value)
        let bytes = Array(name.utf8)
        guard bytes.count == 2, (97...104).contains(bytes[0]), (49...56).contains(bytes[1]) else {
            throw Failure.incompatible("Некорректная клетка \(name)")
        }
        return name
    }

    static func fen(_ position: Any) throws -> String {
        let placements = try items(required(position, "pieces"))
        guard (2...32).contains(placements.count) else {
            throw Failure.incompatible("Неполная позиция: \(placements.count) фигур")
        }
        var squares: [String: String] = [:]
        let letters = ["pawn": "p", "knight": "n", "bishop": "b",
                       "rook": "r", "queen": "q", "king": "k"]
        for placement in placements {
            let coordinate = try square(required(placement, "square"))
            // SwiftProtobuf keeps optional message fields as _piece.
            let piece = try required(placement, "_piece")
            let color = try side(required(piece, "color"))
            let name = try enumCase(required(piece, "type"))
            guard let letter = letters[name], squares[coordinate] == nil else {
                throw Failure.incompatible("Неизвестная фигура или дублирующаяся клетка")
            }
            squares[coordinate] = color == "w" ? letter.uppercased() : letter
        }
        guard squares.values.filter({ $0 == "K" }).count == 1,
              squares.values.filter({ $0 == "k" }).count == 1 else {
            throw Failure.incompatible("В позиции должны быть оба короля")
        }
        var ranks: [String] = []
        for rank in (1...8).reversed() {
            var text = ""
            var empty = 0
            for file in "abcdefgh" {
                if let piece = squares["\(file)\(rank)"] {
                    if empty > 0 { text += String(empty); empty = 0 }
                    text += piece
                } else { empty += 1 }
            }
            if empty > 0 { text += String(empty) }
            ranks.append(text)
        }
        let turn = try side(required(position, "activeColor"))
        var rights = Set<String>()
        for right in try items(required(position, "castlingRights")) {
            let color = try side(required(right, "color"))
            let file = try enumCase(required(right, "rookFile"))
            guard file == "a" || file == "h" else {
                throw Failure.incompatible("Chess960 не поддерживается")
            }
            let letter = file == "h" ? "k" : "q"
            rights.insert(color == "w" ? letter.uppercased() : letter)
        }
        let castling = ["K", "Q", "k", "q"].filter { rights.contains($0) }.joined()
        // Require the field to exist; nil means no EP. Never infer it from pieces.
        guard rawField(position, "_enPassantSquare") != nil else {
            throw Failure.incompatible("Нет поля _enPassantSquare")
        }
        var ep = "-"
        if let value = field(position, "_enPassantSquare") {
            if try enumCase(value) != "unspecified" { ep = try square(value) }
        }
        let halfmove = try integer(required(position, "halfmoveClock"))
        let fullmove = try integer(required(position, "fullmoveNumber"))
        guard fullmove > 0 else { throw Failure.incompatible("Не определён номер хода") }
        return "\(ranks.joined(separator: "/")) \(turn) \(castling.isEmpty ? "-" : castling) \(ep) \(halfmove) \(fullmove)"
    }
}
