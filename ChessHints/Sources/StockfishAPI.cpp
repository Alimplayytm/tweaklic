#include "StockfishAPI.h"
#include "attacks.h"
#include "engine.h"
#include "position.h"
#include "tune.h"
#include "uci.h"
#include <algorithm>
#include <memory>
#include <mutex>
#include <sstream>
#include <stdexcept>

struct CHSFEngine {
    CHSFOutput output;
    void *context;
    std::unique_ptr<Stockfish::Engine> engine;
    void emit(const std::string &line) { output(line.c_str(), context); }
};

CHSFEngine *CHSFCreate(CHSFOutput output, void *context) {
    try {
        static std::once_flag initialized;
        std::call_once(initialized, [] {
            Stockfish::Attacks::init();
            Stockfish::Position::init();
        });
        auto state = std::make_unique<CHSFEngine>();
        state->output = output;
        state->context = context;
        state->engine = std::make_unique<Stockfish::Engine>();
        auto *s = state.get();
        s->engine->set_on_update_no_moves([s](const auto &i) {
            s->emit("info depth " + std::to_string(i.depth) + " score " +
                    Stockfish::UCIEngine::format_score(i.score));
        });
        s->engine->set_on_update_full([s](const auto &i) {
            std::ostringstream text;
            text << "info depth " << i.depth << " multipv " << i.multiPV
                 << " score " << Stockfish::UCIEngine::format_score(i.score)
                 << " nodes " << i.nodes << " nps " << i.nps << " pv " << i.pv;
            s->emit(text.str());
        });
        s->engine->set_on_iter([](const auto &) {});
        s->engine->set_on_start([] {});
        s->engine->set_on_bestmove([s](std::string_view best, std::string_view) {
            s->emit("bestmove " + std::string(best));
        });
        s->engine->set_on_verify_network([](std::string_view) {});
        Stockfish::Tune::init(s->engine->get_options());
        // Verify the embedded, checksum-pinned Lite network before reporting ready.
        s->engine->verify_network();
        return state.release();
    } catch (const std::exception &e) {
        const std::string error = "CHERROR Native Stockfish: " + std::string(e.what());
        output(error.c_str(), context);
        return nullptr;
    } catch (...) {
        output("CHERROR Native Stockfish initialization failed", context);
        return nullptr;
    }
}

void CHSFCommand(CHSFEngine *state, const char *command) {
    if (!state || !command) return;
    try {
        std::string text(command);
        if (text == "uci") {
            state->emit("id name Stockfish 19 Lite Native");
            state->emit("uciok");
        } else if (text == "isready") {
            state->emit("readyok");
        } else if (text == "stop" || text == "quit") {
            state->engine->stop();
        } else if (text.rfind("setoption ", 0) == 0) {
            state->engine->wait_for_search_finished();
            std::istringstream options(text.substr(10));
            state->engine->get_options().setoption(options);
        } else if (text.rfind("position fen ", 0) == 0) {
            state->engine->wait_for_search_finished();
            if (auto error = state->engine->set_position(text.substr(13), {})) {
                throw std::runtime_error(error->what());
            }
        } else if (text.rfind("go ", 0) == 0) {
            state->engine->wait_for_search_finished();
            Stockfish::Search::LimitsType limits;
            limits.startTime = Stockfish::now();
            limits.depth = 14;
            limits.movetime = 15000;
            std::istringstream arguments(text.substr(3));
            std::string key;
            int value;
            while (arguments >> key >> value) {
                if (key == "depth") limits.depth = std::clamp(value, 1, 20);
                else if (key == "movetime") limits.movetime = std::clamp(value, 1, 15000);
            }
            state->engine->go(limits);
        } else {
            state->emit("CHERROR Unsupported native engine command");
        }
    } catch (const std::exception &e) {
        state->emit("CHERROR Native Stockfish: " + std::string(e.what()));
    }
}

void CHSFDestroy(CHSFEngine *state) {
    if (!state) return;
    state->engine->stop();
    state->engine->wait_for_search_finished();
    delete state;
}
