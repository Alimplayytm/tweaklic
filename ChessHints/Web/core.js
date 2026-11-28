'use strict';

// Pure helpers shared by the panel and Node tests.
const HintsCore = (() => {
  function position(Chess, fen, mode, player) {
    const actual = new Chess(fen);
    if (actual.isGameOver()) return null;
    if (mode === 'turn' && actual.turn() !== player) return null;
    if (actual.turn() === player) {
      return { actual: actual.fen(), fen: actual.fen(), preview: false, player };
    }
    if (actual.isCheck()) return null;
    const fields = actual.fen().split(' ');
    fields[1] = player;
    fields[3] = '-';
    const hypothetical = new Chess(fields.join(' '));
    return { actual: actual.fen(), fen: hypothetical.fen(), preview: true, player };
  }

  function playerSide(selection, snapshot, actual, automatic) {
    if (selection === 'w' || selection === 'b') return selection;
    if (!automatic) return actual.turn();
    if (snapshot?.playerSide === 'w' || snapshot?.playerSide === 'b') return snapshot.playerSide;
    return snapshot?.flipped ? 'b' : 'w';
  }

  function displaySquare(index, blackAtBottom) {
    if (!Number.isInteger(index) || index < 0 || index > 63) throw Error('Invalid display index');
    const normal = blackAtBottom ? 63 - index : index;
    return { normal, square: `${'abcdefgh'[normal % 8]}${8 - Math.floor(normal / 8)}` };
  }

  function legalMove(Chess, fen, uci) {
    if (!/^[a-h][1-8][a-h][1-8][qrbn]?$/.test(uci || '')) return null;
    try {
      const board = new Chess(fen);
      return board.move({ from: uci.slice(0, 2), to: uci.slice(2, 4),
        ...(uci[4] ? { promotion: uci[4] } : {}) });
    } catch (_) { return null; }
  }

  function info(line, turn) {
    if (!line.startsWith('info ')) return null;
    const number = key => {
      const match = line.match(new RegExp(`\\b${key} (-?\\d+)\\b`));
      return match ? Number(match[1]) : null;
    };
    const cp = line.match(/\bscore cp (-?\d+)/);
    const mate = line.match(/\bscore mate (-?\d+)/);
    const sign = turn === 'w' ? 1 : -1;
    let score = null;
    if (mate) score = `M${Number(mate[1]) * sign}`;
    else if (cp) {
      const value = Number(cp[1]) * sign / 100;
      score = `${value >= 0 ? '+' : ''}${value.toFixed(2)}`;
    }
    return { depth: number('depth'), nps: number('nps'), score,
      move: line.match(/\bpv ([a-h][1-8][a-h][1-8][qrbn]?)/)?.[1] || null };
  }

  const nativeSessions = new Map();
  let nativeSerial = 0;
  class NativeTransport {
    constructor(send) {
      this.id = `${Date.now()}-${++nativeSerial}`;
      this.send = send;
      nativeSessions.set(this.id, this);
    }
    postMessage(command) {
      if (nativeSessions.has(this.id)) {
        this.send({ type: 'uci', engineID: this.id, command });
      }
    }
    terminate() {
      nativeSessions.delete(this.id);
      this.send({ type: 'uciClose', engineID: this.id });
    }
    static receive(id, line) {
      const session = nativeSessions.get(id);
      if (!session || typeof line !== 'string') return;
      if (line.startsWith('CHERROR ')) session.onerror?.({ message: line.slice(8) });
      else session.onmessage?.({ data: line });
    }
  }

  // One UCI search at a time. Stop is a handshake: do not send a new "go"
  // until bestmove from the discarded search arrives.
  class Engine {
    constructor(createWorker, onError) {
      this.createWorker = createWorker;
      this.onError = onError;
      this.worker = null;
      this.pending = null;
      this.current = null;
      this.ready = false;
      this.timer = null;
      this.guard = null;
    }
    boot() {
      if (this.worker) return;
      try {
        const worker = this.createWorker();
        this.worker = worker;
        worker.onmessage = event => {
          if (this.worker !== worker) return;
          for (const line of String(event.data).split(/\r?\n/)) this.line(line);
        };
        worker.onerror = error => {
          if (this.worker === worker) this.fail(error?.message || 'Ошибка Stockfish. Нажмите «Повторить».');
        };
        worker.onmessageerror = () => {
          if (this.worker === worker) this.fail('Повреждённое сообщение Stockfish.');
        };
        this.guard = setTimeout(() => this.fail('Stockfish не запустился за 30 секунд.'), 30000);
        this.send('uci');
      } catch (error) { this.fail(String(error)); }
    }
    send(command) { this.worker?.postMessage(command); }
    line(line) {
      if (line === 'uciok') this.send('isready');
      else if (line === 'readyok') {
        clearTimeout(this.guard);
        this.ready = true;
        this.pump();
      } else if (line.startsWith('bestmove ')) {
        const job = this.current;
        if (!job) return;
        clearTimeout(this.timer);
        clearTimeout(this.guard);
        this.current = null;
        if (!job.discarded) job.done(line.split(/\s+/)[1]);
        this.pump();
      } else if (this.current && !this.current.discarded && line.startsWith('info ')) {
        this.current.info(line);
      }
    }
    request(job) {
      this.cancel();
      this.pending = job;
      this.boot();
      this.pump();
    }
    pump() {
      if (!this.ready || this.current || !this.pending) return;
      const job = this.pending;
      this.pending = null;
      this.current = job;
      this.send('setoption name Threads value 1');
      this.send('setoption name Hash value 16');
      this.send('setoption name MultiPV value 1');
      this.send(`setoption name UCI_LimitStrength value ${job.elo ? 'true' : 'false'}`);
      if (job.elo) this.send(`setoption name UCI_Elo value ${job.elo}`);
      this.send(`position fen ${job.fen}`);
      this.send(`go depth ${job.depth} movetime 15000`);
      this.timer = setTimeout(() => {
        this.send('stop');
        this.guard = setTimeout(() => this.fail('Stockfish не завершил поиск.'), 3000);
      }, 16000);
    }
    cancel() {
      this.pending = null;
      if (this.current && !this.current.discarded) {
        this.current.discarded = true;
        clearTimeout(this.timer);
        this.send('stop');
        this.guard = setTimeout(() => this.fail('Stockfish не подтвердил остановку.'), 3000);
      }
    }
    dispose() {
      clearTimeout(this.timer);
      clearTimeout(this.guard);
      const worker = this.worker;
      this.worker = null;
      worker?.terminate();
      this.current = this.pending = null;
      this.ready = false;
    }
    fail(message) {
      this.dispose();
      this.onError(message);
    }
  }
  return { position, playerSide, displaySquare, legalMove, info, Engine, NativeTransport };
})();
if (typeof module !== 'undefined') module.exports = HintsCore;
