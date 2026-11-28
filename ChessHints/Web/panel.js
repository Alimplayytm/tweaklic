const $ = id => document.getElementById(id);
const Chess = ChessModule.Chess;
const native = body => window.webkit?.messageHandlers?.hints?.postMessage(body);
let running = false, foreground = true, actual = null, searched = null;
let generation = 0, source = null, miniFlipOverride = false, lastMove = null, model = null;
let assets = null;
const pieces = {
  w: { p: '♙', n: '♘', b: '♗', r: '♖', q: '♕', k: '♔' },
  b: { p: '♟', n: '♞', b: '♝', r: '♜', q: '♛', k: '♚' },
};
const nativeAvailable = Boolean(window.webkit?.messageHandlers?.hints);
const engineName = nativeAvailable ? 'Stockfish 19 Lite · Native' : 'Stockfish 19 Lite · WASM';

function createWorker() {
  if (nativeAvailable) return new HintsCore.NativeTransport(native);
  if (!assets) {
    const binary = atob(wasmBase64);
    const bytes = new Uint8Array(binary.length);
    for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
    assets = {
      wasm: URL.createObjectURL(new Blob([bytes], { type: 'application/wasm' })),
      js: URL.createObjectURL(new Blob([engineSource], { type: 'text/javascript' })),
    };
  }
  return new Worker(`${assets.js}#${encodeURIComponent(assets.wasm)}`);
}
const engine = new HintsCore.Engine(createWorker, message => {
  clearSuggestion();
  $('status').textContent = message;
});
function clearSuggestion() {
  lastMove = null;
  searched = null;
  $('move').textContent = $('score').textContent = '—';
  $('stats').textContent = 'Глубина — · узлов/с —';
  $('preview').textContent = '';
  native({ type: 'move', move: null });
  renderBoard();
}
function renderBoard() {
  const board = $('board');
  board.replaceChildren();
  if (!actual) return;
  const squares = actual.board().flat();
  const flipped = Boolean($('auto').checked && model?.flipped) !== miniFlipOverride;
  for (let index = 0; index < 64; index++) {
    const { normal, square } = HintsCore.displaySquare(index, flipped);
    const piece = squares[normal];
    const file = normal % 8, rank = 8 - Math.floor(normal / 8);
    const cell = document.createElement('div');
    cell.className = `square${(file + rank) % 2 === 0 ? ' dark' : ''}`;
    if (piece?.color === 'w') cell.classList.add('piece-white');
    if (lastMove && [lastMove.from, lastMove.to].includes(square)) cell.classList.add('mark');
    cell.textContent = piece ? pieces[piece.color][piece.type] + '\uFE0E' : '';
    cell.setAttribute('aria-label', `${square} ${piece ? piece.color + piece.type : ''}`);
    board.append(cell);
  }
}
function invalidate() {
  generation++;
  engine.cancel();
  clearSuggestion();
}
function analyse() {
  invalidate();
  if (!running || !foreground || !actual) return;
  const player = HintsCore.playerSide($('side').value, model, actual, $('auto').checked);
  const color = side => side === 'b' ? 'чёрные' : 'белые';
  $('sideStatus').textContent = `Моя сторона: ${color(player)} · очередь: ${color(actual.turn())}`;
  let position;
  try { position = HintsCore.position(Chess, actual.fen(), $('mode').value, player); }
  catch (error) { $('status').textContent = `Недопустимая позиция: ${error.message}`; return; }
  if (!position) {
    $('status').textContent = $('mode').value === 'turn' && actual.turn() !== player
      ? 'Ход соперника. Подсказка за вашу сторону появится после его хода.'
      : 'Нет подсказки: партия завершена или соперник под шахом.';
    return;
  }
  searched = position;
  const token = generation;
  const depth = Math.max(5, Math.min(20, Number($('depth').value) || 14));
  const elo = $('elo').value ? Math.max(1320, Math.min(3190, Number($('elo').value) || 1320)) : null;
  $('status').textContent = `${engineName} · расчёт…`;
  $('preview').textContent = position.preview ? 'Предварительный вариант — ответ соперника НЕ учтён' : '';
  const valid = () => token === generation && running && foreground;
  engine.request({
    fen: position.fen, depth, elo,
    info(line) {
      if (!valid()) return;
      const info = HintsCore.info(line, position.fen.split(' ')[1]);
      if (!info) return;
      if (info.score !== null) $('score').textContent = info.score;
      $('stats').textContent = `Глубина ${info.depth ?? '—'} · узлов/с ${info.nps ?? '—'}`;
      if (info.move) showMove(info.move, position);
    },
    done(move) {
      if (!valid()) return;
      if (!showMove(move, position)) {
        clearSuggestion();
        $('status').textContent = 'Движок не вернул допустимый ход.';
      } else $('status').textContent = `${engineName} · готово`;
    },
  });
}
function showMove(uci, position) {
  const move = HintsCore.legalMove(Chess, position.fen, uci);
  if (!move || move.color !== position.player) return false;
  lastMove = move;
  $('move').textContent = `${move.san} · ${uci}`;
  renderBoard();
  // Manual positions must never draw an arrow over an unrelated app board.
  native({ type: 'move', move: $('auto').checked ? uci : null,
    fen: $('auto').checked ? model?.fen : position.actual });
  return true;
}
function setPosition(fen) {
  actual = null;
  if (typeof fen !== 'string' || fen.trim().split(/\s+/).length !== 6) {
    invalidate();
    $('status').textContent = 'Нужен полный FEN: расположение, очередь, рокировки, en passant и счётчики.';
    return;
  }
  try { actual = new Chess(fen); }
  catch (error) { invalidate(); $('status').textContent = `Ошибка FEN: ${error.message}`; return; }
  renderBoard();
  analyse();
  if (!running) $('status').textContent = 'Позиция получена. Нажмите «Начать».';
}
window.ChessHints = {
  nativeLine(id, line) { HintsCore.NativeTransport.receive(id, line); },
  update(snapshot) {
    model = snapshot;
    $('adapter').textContent = snapshot.adapter || '';
    if (!$('auto').checked) return;
    const key = snapshot.fen ? `${snapshot.source}|${snapshot.flipped}|${snapshot.playerSide}` : null;
    if (key && key === source) return;
    source = key;
    if (snapshot.fen) {
      $('fen').value = snapshot.fen;
      setPosition(snapshot.fen);
    } else {
      actual = null;
      invalidate();
      $('status').textContent = snapshot.status || 'Ожидание позиции…';
    }
  },
  pause() {
    foreground = false;
    generation++;
    engine.dispose();
    clearSuggestion();
    $('status').textContent = 'Анализ приостановлен в фоне.';
  },
  resume() { foreground = true; source = null; },
};
$('run').onclick = () => {
  running = !running;
  $('run').textContent = running ? 'Остановить' : 'Начать';
  analyse();
  if (!running) {
    engine.dispose();
    $('status').textContent = 'Анализ остановлен.';
  }
};
$('retry').onclick = () => { engine.dispose(); analyse(); };
$('close').onclick = () => native({ type: 'close' });
$('flip').onclick = () => { miniFlipOverride = !miniFlipOverride; renderBoard(); };
$('apply').onclick = () => {
  $('auto').checked = false;
  source = null;
  setPosition($('fen').value.trim());
};
$('auto').onchange = () => {
  source = null;
  invalidate();
  if ($('auto').checked && model) window.ChessHints.update(model);
  else if (!$('auto').checked) setPosition($('fen').value.trim());
};
for (const id of ['mode', 'side', 'depth', 'elo']) {
  $(id).onchange = () => {
    try {
      localStorage.setItem('ChessHints.preferences', JSON.stringify(Object.fromEntries(
        ['mode', 'side', 'depth', 'elo'].map(key => [key, $(key).value]))));
    } catch (_) {}
    analyse();
  };
}
try {
  const settings = JSON.parse(localStorage.getItem('ChessHints.preferences') || '{}');
  for (const id of ['mode', 'side', 'depth', 'elo']) if (settings[id] != null) $(id).value = settings[id];
} catch (_) {}
window.addEventListener('pagehide', () => {
  engine.dispose();
  if (assets) { URL.revokeObjectURL(assets.js); URL.revokeObjectURL(assets.wasm); assets = null; }
});
