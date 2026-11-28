import Foundation

// Mirror fixtures have the same stored-field shapes found in the app metadata.
enum Color { case white, black, unspecified }
enum Kind { case pawn, knight, bishop, rook, queen, king }
enum Square { case a1, e1, h1, a8, e8, h8, e5, d5, d6, a3, unspecified }
enum File { case a, h, d }
struct Piece { let color: Color; let type: Kind }
struct Placement { let square: Square; let _piece: Piece? }
struct Right { let color: Color; let rookFile: File }
struct Position {
    var pieces: [Placement]
    var activeColor: Color = .white
    var castlingRights: [Right] = []
    var _enPassantSquare: Square?
    var halfmoveClock: Int32 = 0
    var fullmoveNumber: UInt32 = 1
}
struct BoardVisual { let perspective: Color }
struct GameState { let perspective: Color }
struct BoardFixture {
    let isFlipped: Bool
    let boardView: BoardVisual
    let currentGameState: GameState
}

@main
struct ReflectionTests {
    static func main() throws {
        let kings = [
            Placement(square: .e1, _piece: Piece(color: .white, type: .king)),
            Placement(square: .e8, _piece: Piece(color: .black, type: .king))
        ]
        var position = Position(pieces: kings)
        try check(CHPositionReader.fen(position) == "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
        position.pieces += [
            Placement(square: .a1, _piece: Piece(color: .white, type: .rook)),
            Placement(square: .h1, _piece: Piece(color: .white, type: .rook)),
            Placement(square: .a8, _piece: Piece(color: .black, type: .rook)),
            Placement(square: .h8, _piece: Piece(color: .black, type: .rook))
        ]
        position.castlingRights = [
            Right(color: .white, rookFile: .h), Right(color: .white, rookFile: .a),
            Right(color: .black, rookFile: .h), Right(color: .black, rookFile: .a)
        ]
        try check(CHPositionReader.fen(position) == "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        position.castlingRights = []
        try check(CHPositionReader.fen(position).contains(" w - - "))
        position.pieces += [
            Placement(square: .e5, _piece: Piece(color: .white, type: .pawn)),
            Placement(square: .d5, _piece: Piece(color: .black, type: .pawn))
        ]
        position._enPassantSquare = .d6
        position.fullmoveNumber = 3
        try check(CHPositionReader.fen(position) == "r3k2r/8/8/3pP3/8/8/8/R3K2R w - d6 0 3")
        position.activeColor = .black
        position.halfmoveClock = 17
        position._enPassantSquare = nil
        try check(CHPositionReader.fen(position).hasSuffix(" b - - 17 3"))
        position.castlingRights = [Right(color: .white, rookFile: .d)]
        expectFailure(position)
        position.castlingRights = []
        position.pieces.append(kings[0])
        expectFailure(position)
        position.pieces = [kings[0]]
        expectFailure(position)
        // Regression: black-at-bottom with isFlipped == false was read as white.
        let black = BoardFixture(isFlipped: false, boardView: BoardVisual(perspective: .black),
                                 currentGameState: GameState(perspective: .black))
        let blackSides = try CHPositionReader.boardSides(black)
        precondition(blackSides.blackAtBottom && blackSides.playerSide == "b")
        let white = BoardFixture(isFlipped: false, boardView: BoardVisual(perspective: .white),
                                 currentGameState: GameState(perspective: .white))
        let whiteSides = try CHPositionReader.boardSides(white)
        precondition(!whiteSides.blackAtBottom && whiteSides.playerSide == "w")
        // A manual visual flip must not silently switch the player's side.
        let flippedBlack = BoardFixture(isFlipped: true, boardView: BoardVisual(perspective: .white),
                                        currentGameState: GameState(perspective: .black))
        let flippedSides = try CHPositionReader.boardSides(flippedBlack)
        precondition(!flippedSides.blackAtBottom && flippedSides.playerSide == "b")
        print("Swift reflection FEN fixtures: all passed (castling, EP, counters, color, rejection)")
    }

    static func check(_ condition: @autoclosure () throws -> Bool) rethrows {
        let result = try condition()
        precondition(result, "Unexpected FEN")
    }

    static func expectFailure(_ position: Position) {
        do {
            _ = try CHPositionReader.fen(position)
            fatalError("Invalid fixture was accepted")
        } catch {}
    }
}
