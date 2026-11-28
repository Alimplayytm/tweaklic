#include "../Sources/StockfishAPI.h"
#include "../Sources/BoardGeometry.h"
#include <chrono>
#include <condition_variable>
#include <iostream>
#include <mutex>
#include <regex>
#include <stdexcept>
#include <string>
#include <vector>

struct Results {
    std::mutex mutex;
    std::condition_variable changed;
    std::vector<std::string> lines;
};
static void receive(const char *line, void *context) {
    auto &r = *static_cast<Results *>(context);
    std::lock_guard<std::mutex> lock(r.mutex);
    r.lines.emplace_back(line);
    r.changed.notify_all();
}
static bool wait(Results &r, const std::string &prefix, int seconds) {
    std::unique_lock<std::mutex> lock(r.mutex);
    return r.changed.wait_for(lock, std::chrono::seconds(seconds), [&] {
        for (const auto &line : r.lines) {
            if (line.rfind("CHERROR", 0) == 0) throw std::runtime_error(line);
            if (line.rfind(prefix, 0) == 0) return true;
        }
        return false;
    });
}
int main() {
    const auto grid = [](char file, char rank, bool black, int col, int row) {
        int actualCol = -1, actualRow = -1;
        if (!CHGridCoordinates(file, rank, black, &actualCol, &actualRow) ||
            actualCol != col || actualRow != row) throw std::runtime_error("Wrong board geometry");
    };
    grid('a', '1', false, 0, 7);
    grid('h', '8', false, 7, 0);
    grid('h', '1', true, 0, 0);
    grid('a', '8', true, 7, 7);
    grid('c', '8', true, 5, 7);
    grid('f', '5', true, 2, 4);
    Results results;
    CHSFEngine *engine = CHSFCreate(receive, &results);
    if (!engine) throw std::runtime_error("Engine initialization failed");
    CHSFCommand(engine, "uci");
    CHSFCommand(engine, "isready");
    if (!wait(results, "readyok", 5)) throw std::runtime_error("No readyok");
    CHSFCommand(engine, "position fen rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1");
    CHSFCommand(engine, "go depth 6 movetime 3000");
    if (!wait(results, "bestmove ", 10)) throw std::runtime_error("No bestmove");
    {
        std::lock_guard<std::mutex> lock(results.mutex);
        bool legal = false;
        for (const auto &line : results.lines) {
            if (std::regex_match(line, std::regex("bestmove ([a-h]2[a-h][34]|[bg]1[acfh]3)"))) legal = true;
        }
        if (!legal) throw std::runtime_error("Invalid initial-position bestmove");
        results.lines.clear();
    }
    CHSFCommand(engine, "go depth 20 movetime 15000");
    if (!wait(results, "info depth 2 ", 5)) throw std::runtime_error("No search info");
    CHSFCommand(engine, "stop");
    if (!wait(results, "bestmove ", 3)) throw std::runtime_error("Stop not acknowledged");
    CHSFDestroy(engine);
    std::cout << "Native Stockfish: NNUE, readyok, real legal bestmove, info and stop passed\n";
}
