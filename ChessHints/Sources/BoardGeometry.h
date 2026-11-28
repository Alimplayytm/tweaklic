#pragma once
// Algebraic coordinates remain absolute. Only rendering applies orientation.
static inline int CHGridCoordinates(int fileCharacter, int rankCharacter, int blackAtBottom,
                                     int *column, int *row) {
    int file = fileCharacter - 'a';
    int rank = rankCharacter - '1';
    if (file < 0 || file > 7 || rank < 0 || rank > 7) return 0;
    *column = blackAtBottom ? 7 - file : file;
    *row = blackAtBottom ? rank : 7 - rank;
    return 1;
}
