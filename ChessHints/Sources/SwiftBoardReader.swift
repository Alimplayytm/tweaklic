import UIKit

@objc(CHSwiftBoardReader)
final class CHSwiftBoardReader: NSObject {
    @objc(snapshotForBoard:)
    static func snapshot(for board: UIView) -> NSDictionary {
        do {
            let state = try CHPositionReader.required(board, "currentGameState")
            let position = try CHPositionReader.required(state, "position")
            let fen = try CHPositionReader.fen(position)
            guard let squares = CHPositionReader.field(board, "boardView") as? UIView else {
                throw CHPositionReader.Failure.incompatible("Не найдены ориентация/границы SwiftChessBoard")
            }
            let sides = try CHPositionReader.boardSides(board)
            var busy = false
            if let pieces = CHPositionReader.field(board, "piecesOverlayView") {
                busy = CHPositionReader.field(pieces, "draggingPiece") != nil
                if let views = CHPositionReader.field(pieces, "boardPieceViews") {
                    for pair in Mirror(reflecting: views).children {
                        if let view = CHPositionReader.field(pair.value, "value"),
                           let state = CHPositionReader.field(view, "state"),
                           let name = try? CHPositionReader.enumCase(state),
                           ["moving", "dragging", "capturing", "removing"].contains(name) {
                            busy = true
                        }
                    }
                }
            }
            return ["fen": fen, "flipped": sides.blackAtBottom, "playerSide": sides.playerSide,
                    "geometry": squares, "busy": busy, "adapter": "SwiftChessBoard v4"]
        } catch {
            return ["status": "SwiftChessBoard: \(error)"]
        }
    }
}
