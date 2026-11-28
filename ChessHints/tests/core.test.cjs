'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { Chess } = require('../build/assets/chess.cjs');
const core = require('../Web/core.js');

test('actual and preview are separate; EP is removed only from preview', () => {
  const board = new Chess();
  board.move('e4'); board.move('a6'); board.move('e5'); board.move('d5');
  const fen = board.fen();
  assert.equal(fen.split(' ')[3], 'd6');
  const preview = core.position(Chess, fen, 'preview', 'b');
  assert.equal(preview.actual, fen);
  assert.equal(preview.fen.split(' ')[1], 'b');
  assert.equal(preview.fen.split(' ')[3], '-');
  assert.equal(core.position(Chess, fen, 'turn', 'b'), null);
  assert.equal(core.position(Chess, fen, 'turn', 'w').fen, fen);
});

test('check and terminal positions have no hypothetical preview', () => {
  const board = new Chess();
  for (const move of ['e4', 'f6', 'Qh5']) board.move(move);
  assert.equal(board.isCheck(), true);
  assert.equal(core.position(Chess, board.fen(), 'preview', 'w'), null);
  const mate = new Chess('7k/6Q1/5K2/8/8/8/8/8 b - - 0 1');
  assert.equal(core.position(Chess, mate.fen(), 'turn', 'b'), null);
});

test('four castlings, EP and promotion are legal SAN moves', () => {
  for (const [side, uci, san] of [
    ['w', 'e1g1', 'O-O'], ['w', 'e1c1', 'O-O-O'],
    ['b', 'e8g8', 'O-O'], ['b', 'e8c8', 'O-O-O'],
  ]) {
    const fen = `r3k2r/8/8/8/8/8/8/R3K2R ${side} KQkq - 0 1`;
    assert.equal(core.legalMove(Chess, fen, uci).san, san);
  }
  assert.equal(core.legalMove(Chess, new Chess().fen(), 'e1g1'), null);
  assert.equal(core.legalMove(Chess, '7k/P7/8/8/8/8/8/7K w - - 0 1', 'a7a8q').san, 'a8=Q+');
  assert.equal(core.legalMove(Chess, '7k/8/8/3pP3/8/8/8/7K w - d6 0 1', 'e5d6').san, 'exd6');
});

test('score is white-relative and missing stats are not invented', () => {
  assert.equal(core.info('info depth 14 score cp 125 pv e7e5', 'b').score, '-1.25');
  assert.equal(core.info('info score mate -3 pv e2e4', 'b').score, 'M3');
  assert.equal(core.info('info string loading', 'w').nps, null);
});

test('UCI stop waits for old bestmove; stale results never reach UI', () => {
  const commands = [], results = [];
  const worker = { postMessage: command => commands.push(command), terminate() {} };
  const engine = new core.Engine(() => worker, error => { throw Error(error); });
  const job = id => ({ fen: new Chess().fen(), depth: 5, elo: null,
    info: line => results.push([id, line]), done: move => results.push([id, move]) });
  engine.request(job('old'));
  worker.onmessage({ data: 'uciok\nreadyok' });
  assert.equal(commands.filter(c => c.startsWith('go ')).length, 1);
  engine.request(job('new'));
  assert.equal(commands.at(-1), 'stop');
  assert.equal(commands.filter(c => c.startsWith('go ')).length, 1);
  worker.onmessage({ data: 'info depth 3 pv e2e4\nbestmove e2e4' });
  assert.equal(commands.filter(c => c.startsWith('go ')).length, 2);
  assert.deepEqual(results, []);
  worker.onmessage({ data: 'bestmove d2d4' });
  assert.deepEqual(results, [['new', 'd2d4']]);
  engine.dispose();
});

test('dispose during engine startup prevents late queued searches', () => {
  const commands = [];
  const worker = { postMessage: c => commands.push(c), terminate() {} };
  const engine = new core.Engine(() => worker, () => {});
  engine.request({ fen: new Chess().fen(), depth: 5, info() {}, done() {} });
  engine.dispose();
  worker.onmessage({ data: 'uciok\nreadyok' });
  assert.deepEqual(commands, ['uci']);
});

test('native transport routes UCI and ignores closed-session output', () => {
  const sent = [], received = [], errors = [];
  const transport = new core.NativeTransport(body => sent.push(body));
  transport.onmessage = event => received.push(event.data);
  transport.onerror = event => errors.push(event.message);
  transport.postMessage('uci');
  assert.equal(sent[0].type, 'uci');
  core.NativeTransport.receive(transport.id, 'uciok');
  core.NativeTransport.receive(transport.id, 'CHERROR missing net');
  assert.deepEqual(received, ['uciok']);
  assert.deepEqual(errors, ['missing net']);
  transport.terminate();
  core.NativeTransport.receive(transport.id, 'bestmove e2e4');
  transport.postMessage('go depth 8');
  assert.equal(sent.at(-1).type, 'uciClose');
  assert.deepEqual(received, ['uciok']);
});

test('player side is separate from rotation; explicit color wins', () => {
  const board = new Chess();
  assert.equal(core.playerSide('auto', { playerSide: 'b', flipped: false }, board, true), 'b');
  assert.equal(core.playerSide('auto', { playerSide: 'w', flipped: true }, board, true), 'w');
  assert.equal(core.playerSide('b', { playerSide: 'w', flipped: false }, board, true), 'b');
  assert.equal(core.playerSide('auto', { playerSide: 'b' }, board, false), 'w');
});

test('mini-board rotation preserves absolute UCI coordinates', () => {
  assert.equal(core.displaySquare(0, false).square, 'a8');
  assert.equal(core.displaySquare(63, false).square, 'h1');
  assert.equal(core.displaySquare(0, true).square, 'h1');
  assert.equal(core.displaySquare(63, true).square, 'a8');
  assert.equal(core.displaySquare(61, true).square, 'c8');
  assert.equal(core.displaySquare(34, true).square, 'f5');
});

test('screenshot regression: black player never analyses white Qxf7 preview', () => {
  const board = new Chess();
  for (const move of ['e4', 'e5', 'Qf3', 'Nf6', 'Bc4', 'd6', 'g4']) board.move(move);
  const player = core.playerSide('auto', { playerSide: 'b', flipped: true }, board, true);
  const position = core.position(Chess, board.fen(), 'preview', player);
  assert.equal(position.player, 'b');
  assert.equal(position.preview, false);
  assert.equal(new Chess(position.fen).turn(), 'b');
  assert.equal(core.legalMove(Chess, position.fen, 'f3f7'), null);
  board.move('Nc6');
  assert.equal(core.position(Chess, board.fen(), 'turn', 'b'), null);
  const preview = core.position(Chess, board.fen(), 'preview', 'b');
  assert.equal(preview.player, 'b');
  assert.equal(new Chess(preview.fen).turn(), 'b');
  assert.equal(core.legalMove(Chess, preview.fen, 'f3f7'), null);
  for (const move of ['g5', 'Nb4', 'gxf6', 'gxf6', 'Qxf6', 'a6']) board.move(move);
  const queenScreenshot = core.position(Chess, board.fen(), 'preview', 'b');
  assert.equal(queenScreenshot.player, 'b');
  assert.equal(new Chess(queenScreenshot.fen).turn(), 'b');
  assert.equal(core.legalMove(Chess, queenScreenshot.fen, 'f6f7'), null);
});
