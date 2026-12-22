import assert from "node:assert/strict";
import { createConnection } from "node:net";

const host = process.env.TEST_HOST || "127.0.0.1";
const httpPort = process.env.HTTP_PORT || 8080;
const tcpPort = Number(process.env.TCP_PORT || 5000);
const connections = [];

function inbox(send, close, subscribe) {
  const backlog = [];
  let waiter;
  subscribe(line => {
    const message = JSON.parse(line);
    if (waiter && waiter.match(message)) {
      waiter.resolve(message);
      waiter = undefined;
    } else backlog.push(message);
  });
  const peer = {
    send: value => send(JSON.stringify(value)),
    close,
    next(match) {
      const index = backlog.findIndex(match);
      if (index >= 0) return Promise.resolve(backlog.splice(index, 1)[0]);
      return new Promise((resolve, reject) => {
        const timeout = setTimeout(() => reject(new Error("Timed out. Inbox: " +
          JSON.stringify(backlog.slice(-4)))), 12000);
        waiter = { match, resolve: value => { clearTimeout(timeout); resolve(value); } };
      });
    }
  };
  connections.push(peer);
  return peer;
}

async function websocket() {
  const socket = new WebSocket(`ws://${host}:${httpPort}/ws`);
  await new Promise((resolve, reject) => {
    socket.addEventListener("open", resolve, { once: true });
    socket.addEventListener("error", reject, { once: true });
  });
  return inbox(line => socket.send(line), () => socket.close(),
    handler => socket.addEventListener("message", event => handler(event.data)));
}

async function tcp() {
  const socket = createConnection(tcpPort, host);
  await new Promise((resolve, reject) => {
    socket.once("connect", resolve);
    socket.once("error", reject);
  });
  socket.setEncoding("utf8");
  return inbox(line => socket.write(line + "\n"), () => socket.destroy(), handler => {
    let buffer = "";
    socket.on("data", chunk => {
      buffer += chunk;
      let end;
      while ((end = buffer.indexOf("\n")) >= 0) {
        handler(buffer.slice(0, end));
        buffer = buffer.slice(end + 1);
      }
    });
  });
}

const joined = p => p.next(m => m.type === "joined");
const err = (p, code) => p.next(m => m.type === "error" && m.code === code);
const settled = (p, revision, active = true) => p.next(m =>
  m.type === "state" && m.active === active && !m.busy && m.revision === revision);
const move = (x, y) => ({ type: "move", x, y });
const wall = (dir, x, y) => ({ type: "wall", dir, x, y });

async function match(north, south) {
  north.send({ type: "create", mode: "online" });
  const first = await joined(north);
  assert.equal(first.seat, 1);
  await settled(north, 0, false);
  south.send({ type: "join", room: first.room });
  const second = await joined(south);
  assert.equal(second.seat, 2);
  assert.deepEqual((await settled(north, 0)).board, (await settled(south, 0)).board);
  return second;
}

async function syncTurn(north, south, revision, action) {
  (revision % 2 ? south : north).send({ type: "act", revision, action });
  const first = await settled(north, revision + 1);
  const second = await settled(south, revision + 1);
  assert.deepEqual(first, second);
  return first;
}

try {
  const page = await fetch(`http://${host}:${httpPort}/`);
  assert.equal(page.status, 200);
  assert.match(await page.text(), /<canvas/);

  const n = await websocket(), s = await tcp();
  const ticket = await match(n, s);
  const intruder = await tcp();
  intruder.send({ type: "join", room: ticket.room });
  await err(intruder, "room_full");
  intruder.send({ type: "join", room: ticket.room, token: "invalid" });
  await err(intruder, "invalid_ticket");
  s.send({ type: "act", revision: 0, action: move(4, 7) });
  await err(s, "not_your_turn");
  n.send({ type: "act", revision: 10, action: move(3, 0) });
  await err(n, "old_revision");
  n.send({ type: "act", revision: 0, action: move(4, 2) });
  await err(n, "illegal_move");
  assert.equal((await settled(n, 0)).board.north.y, 0);

  const moves = [move(3, 0), wall("h", 0, 1), move(2, 0), move(4, 7), move(1, 0), move(4, 6), move(0, 0)];
  for (const [revision, action] of moves.entries()) await syncTurn(n, s, revision, action);

  s.send({ type: "act", revision: 7, action: wall("v", 1, 0) });
  await err(s, "path_blocked");
  const afterReject = await settled(s, 7);
  assert.equal(afterReject.board.southWalls, 7);
  assert.deepEqual(afterReject.board.walls, [{ dir: "h", x: 0, y: 1 }]);

  s.close();
  assert.equal((await settled(n, 7, false)).southOnline, false);
  n.send({ type: "act", revision: 7, action: move(0, 1) });
  await err(n, "waiting");
  const resumed = await websocket();
  resumed.send({ type: "join", room: ticket.room, token: ticket.token });
  assert.equal((await joined(resumed)).seat, 2);
  assert.deepEqual((await settled(resumed, 7)).board, afterReject.board);
  await settled(n, 7);
  await syncTurn(n, resumed, 7, wall("v", 3, 3));
  console.log("WebSocket ↔ TCP: synchronization, turn order, illegal moves, path check and reconnection passed");

  const a = await tcp(), b = await tcp();
  await match(a, b);
  await syncTurn(a, b, 0, move(3, 0));
  await syncTurn(a, b, 1, move(5, 8));
  for (let y = 1; y < 8; y++) {
    await syncTurn(a, b, 2*y, move(3, y));
    await syncTurn(a, b, 2*y+1, move(5, 8-y));
  }
  const won = await syncTurn(a, b, 16, move(3, 8));
  assert.equal(won.board.winner, 1);
  assert.deepEqual(won.board.moves, []);
  b.send({ type: "act", revision: 17, action: move(5, 0) });
  await err(b, "finished");
  console.log("TCP ↔ TCP: complete game, home gates and terminal state passed");

  const solo = await websocket();
  solo.send({ type: "create", mode: "solo" });
  await joined(solo);
  await settled(solo, 0);
  solo.send({ type: "act", revision: 0, action: move(4, 1) });
  const afterBot = await settled(solo, 2);
  assert.equal(afterBot.last.seat, 2);
  assert.equal(afterBot.board.turn, 1);
  assert.deepEqual(afterBot.last.action, move(4, 7));
  console.log("Solo: bot returned a game-engine validated minimax move");
} finally {
  for (const peer of connections) peer.close();
}
