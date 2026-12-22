"use strict";

const element = id => document.getElementById(id);
const canvas = element("board");
const ctx = canvas.getContext("2d");
const tools = [...document.querySelectorAll("[data-tool]")];
const theme = getComputedStyle(document.documentElement);
const colors = {
  1: theme.getPropertyValue("--north").trim(),
  2: theme.getPropertyValue("--south").trim()
};
const cell = 54, gap = 8, stride = cell + gap, pad = 32, dimension = 9 * stride - gap + 2 * pad;

const initial = {
  turn: 1, north: { x: 4, y: 0 }, south: { x: 4, y: 8 },
  northWalls: 8, southWalls: 8, walls: [], winner: 0, moves: []
};

const errors = {
  invalid_command: "Неизвестная команда.", invalid_action: "Выбери допустимую клетку или место для стены.",
  illegal_move: "На эту клетку сейчас нельзя попасть.", wall_conflict: "Стена пересекается или накладывается на другую.",
  path_blocked: "Эта стена полностью перекроет путь к воротам.", no_walls: "Стены закончились.",
  waiting: "Дождись подключения соперника.", not_your_turn: "Сейчас ход соперника.",
  finished: "Партия уже закончилась.", busy: "Ход ещё обрабатывается.",
  room_full: "В комнате уже заняты оба места.", room_missing: "Комната закрыта или такого кода нет.",
  invalid_ticket: "Место в партии недоступно.", seat_moved: "Партия открыта в другой вкладке.",
  engine_error: "Ошибка движка. Попробуй сделать ход ещё раз.", room_limit: "Все комнаты заняты. Попробуй позже.",
  old_revision: "Поле уже обновилось. Повтори ход.", already_joined: "Ты уже в этой комнате.",
  room_expired: "Комната закрылась из-за бездействия."
};

let socket, retry, connecting = false;
let session = null, state = null, pending = false;
let tool = "move", hover = null, keyboard = null;

const inviteFromUrl = new URL(location.href).searchParams.get("room");
if (inviteFromUrl) element("room-code").value = inviteFromUrl.slice(0, 6);
try {
  const saved = JSON.parse(sessionStorage.getItem("rubezh-room"));
  if (saved?.room && saved?.token && (!inviteFromUrl || saved.room === inviteFromUrl)) session = saved;
} catch { /* Storage can be disabled. */ }

function saveSession(value) {
  session = value;
  try {
    if (value) sessionStorage.setItem("rubezh-room", JSON.stringify(value));
    else sessionStorage.removeItem("rubezh-room");
  } catch { /* The current connection still works. */ }
}

function send(message) {
  if (socket?.readyState !== WebSocket.OPEN) return false;
  socket.send(JSON.stringify(message));
  return true;
}

function notice(message = "") {
  element("notice").textContent = message;
  element("notice").hidden = !message;
}

function reset() {
  saveSession(null);
  state = null;
  pending = false;
  connecting = false;
  tool = "move";
  hover = keyboard = null;
  const url = new URL(location.href);
  url.searchParams.delete("room");
  history.replaceState(null, "", url);
  render();
}

function connect() {
  clearTimeout(retry);
  socket = new WebSocket((location.protocol === "https:" ? "wss:" : "ws:") + "//" + location.host + "/ws");
  socket.onopen = () => {
    connecting = Boolean(session);
    if (session) send({ type: "join", room: session.room, token: session.token });
    render();
  };
  socket.onmessage = event => {
    const message = JSON.parse(event.data);
    if (message.type === "joined") {
      saveSession({ room: message.room, seat: message.seat, token: message.token });
      notice();
    }
    if (message.type === "state" && message.room === session?.room) {
      if (!state || message.revision !== state.revision) {
        tool = "move";
        hover = keyboard = null;
      }
      state = message;
      connecting = false;
      pending = false;
    }
    if (message.type === "error") {
      pending = false;
      connecting = false;
      if (["room_expired", "invalid_ticket", "seat_moved"].includes(message.code) ||
          (message.code === "room_missing" && session)) reset();
      notice(errors[message.code] || "Команда отклонена.");
    }
    render();
  };
  socket.onclose = () => {
    connecting = false;
    pending = false;
    render();
    retry = setTimeout(connect, 1300);
  };
  render();
}

function enter(request) {
  notice();
  connecting = send(request);
  render();
}

function canPlay() {
  return socket?.readyState === WebSocket.OPEN && session && state?.active &&
    !state.board.winner && !state.busy && !pending && !connecting && state.board.turn === session.seat;
}

function act(action) {
  if (!canPlay()) return;
  notice();
  pending = send({ type: "act", revision: state.revision, action });
  render();
}

function render() {
  const connected = socket?.readyState === WebSocket.OPEN;
  const room = Boolean(session && state);
  const indicator = element("connection");
  indicator.classList.toggle("ready", connected);
  indicator.lastElementChild.textContent = connected ? "На связи" : "Подключение";
  for (const id of ["solo", "online", "join"]) element(id).disabled = !connected || connecting;
  element("lobby").hidden = room;
  element("game").hidden = !room;
  if (room) {
    const board = state.board;
    const myTurn = board.turn === session.seat;
    const solo = state.mode === "solo";
    element("mode-label").textContent = solo ? "Партия с ботом" : state.started ? "Комната " + state.room : "Сетевая партия";
    element("invite").hidden = solo || state.started;
    element("invite-code").textContent = state.room;
    element("counter").textContent = "ХОД " + String(state.revision).padStart(2, "0");
    element("north-walls").textContent = board.northWalls;
    element("south-walls").textContent = board.southWalls;
    element("north-label").textContent = session.seat === 1 ? "Ты" : state.northOnline ? "Соперник" : "Вне сети";
    element("south-label").textContent = solo ? "Бот" : session.seat === 2 ? "Ты" : state.southOnline ? "Соперник" : "Вне сети";
    for (const seat of [1, 2]) {
      element("player-" + seat).classList.toggle("current", state.active && !board.winner && board.turn === seat);
    }
    let title, description = "";
    if (board.winner) {
      title = board.winner === session.seat ? "Победа!" : "Соперник победил";
    } else if (!connected || connecting) {
      title = "Связь потеряна"; description = "Восстанавливаем подключение к партии.";
    } else if (!state.active) {
      title = state.started ? "Соперник отключился" : "Ждём соперника";
      description = state.started ? "Партия продолжится после его возвращения." : "Передай другу код или ссылку на комнату.";
    } else if (pending || state.busy && myTurn) {
      title = "Проверяем ход";
    } else if (myTurn) {
      title = "Твой ход";
    } else {
      title = solo ? "Бот думает" : "Ход соперника";
    }
    element("status").textContent = title;
    element("status-detail").textContent = description;
    element("status-detail").hidden = !description;
    const stock = session.seat === 1 ? board.northWalls : board.southWalls;
    for (const button of tools) {
      button.disabled = !canPlay() || button.dataset.tool !== "move" && !stock;
      button.setAttribute("aria-pressed", String(button.dataset.tool === tool));
    }
    element("tool-hint").hidden = tool === "move";
  } else element("counter").textContent = "ХОД 00";
  draw();
}

function rect(x, y, width, height, fill) {
  ctx.fillStyle = fill;
  ctx.fillRect(x, y, width, height);
}

function circle(x, y, radius, fill) {
  ctx.beginPath();
  ctx.arc(x, y, radius, 0, 2 * Math.PI);
  ctx.fillStyle = fill;
  ctx.fill();
}

function origin(n) { return pad + n * stride; }
function center(n) { return origin(n) + cell / 2; }
function edge(n) { return origin(n) - gap / 2; }

function paintWall(wall, fill, preview = false) {
  const x = edge(wall.x), y = edge(wall.y);
  const length = 2 * stride - 4, thickness = 6;
  ctx.globalAlpha = preview ? .6 : 1;
  if (wall.dir === "h") rect(x + 2, y + stride - thickness / 2, length, thickness, fill);
  else rect(x + stride - thickness / 2, y + 2, thickness, length, fill);
  ctx.globalAlpha = 1;
}

function draw() {
  const scale = canvas.width / dimension;
  if (!scale) return;
  ctx.setTransform(scale, 0, 0, scale, 0, 0);
  ctx.clearRect(0, 0, dimension, dimension);

  const board = state?.board || initial;
  const marker = hover || keyboard;
  const playing = canPlay();
  const color = colors[session?.seat] || colors[1];
  const last = state?.last?.action;
  const start = edge(0), size = 9 * stride;
  rect(start, start, size, size, "#fffefa");

  for (const [row, seat] of [[0, 2], [8, 1]]) {
    for (let x = 3; x <= 5; x++) {
      rect(edge(x), edge(row), stride, stride, colors[seat] + "12");
      const baseline = row === 0 ? start + 1 : edge(9) - 4;
      rect(edge(x) + 1, baseline, stride - 2, 3, colors[seat]);
    }
  }

  if (last?.type === "move") {
    rect(edge(last.x), edge(last.y), stride, stride, "#2829240e");
  }
  if (playing && tool === "move" && marker) {
    rect(edge(marker.x), edge(marker.y), stride, stride, color + "20");
  }

  ctx.strokeStyle = "#cbc6b8";
  ctx.lineWidth = 1;
  ctx.beginPath();
  for (let i = 0; i <= 9; i++) {
    const line = edge(i);
    ctx.moveTo(line, start); ctx.lineTo(line, edge(9));
    ctx.moveTo(start, line); ctx.lineTo(edge(9), line);
  }
  ctx.stroke();

  ctx.font = "13px ui-monospace, monospace";
  ctx.textAlign = "center";
  ctx.textBaseline = "middle";
  ctx.fillStyle = "#626059";
  for (let i = 0; i < 9; i++) {
    ctx.fillText(String(i + 1), 12, center(i));
    ctx.fillText(String.fromCharCode(65 + i), center(i), dimension - 12);
  }

  if (playing && tool === "move") {
    for (const move of board.moves) circle(center(move.x), center(move.y), 4, color);
  }
  for (const wall of board.walls) {
    const recent = last?.type === "wall" && last.dir === wall.dir && last.x === wall.x && last.y === wall.y;
    paintWall(wall, recent ? "#696659" : "#292929");
  }
  if (playing && tool !== "move" && marker) {
    paintWall({ ...marker, dir: tool }, color, true);
  }

  for (const [seat, pawn] of [[1, board.north], [2, board.south]]) {
    const x = center(pawn.x), y = center(pawn.y), fill = colors[seat];
    const current = board.turn === seat && state?.active && !board.winner;
    if (seat === 1) {
      if (current) circle(x, y, 21, fill + "2e");
      circle(x, y, 15, fill);
    } else {
      if (current) rect(x - 19, y - 19, 38, 38, fill + "2e");
      rect(x - 13, y - 13, 26, 26, fill);
    }
  }
}

function setTool(value) {
  const button = tools.find(item => item.dataset.tool === value);
  if (!button || button.disabled) return;
  tool = value; hover = keyboard = null; render();
}

function point(event, wall = tool !== "move") {
  const rect = canvas.getBoundingClientRect();
  const x = (event.clientX - rect.left) * dimension / rect.width;
  const y = (event.clientY - rect.top) * dimension / rect.height;
  const limit = wall ? 8 : 9;
  const inset = edge(0) + (wall ? stride / 2 : 0);
  const ox = x - inset, oy = y - inset;
  const i = Math.floor(ox / stride), j = Math.floor(oy / stride);
  if (i < 0 || j < 0 || i >= limit || j >= limit) return null;
  return { x: i, y: j };
}

function playAt(pos) {
  if (!pos) return;
  if (tool === "move") act({ type: "move", ...pos });
  else act({ type: "wall", dir: tool, ...pos });
}

canvas.addEventListener("pointermove", e => { hover = point(e); draw(); });
canvas.addEventListener("pointerleave", () => { hover = null; draw(); });
canvas.addEventListener("click", e => playAt(point(e)));
canvas.addEventListener("keydown", e => {
  if (!canPlay()) return;
  const directions = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
  if (directions[e.key]) {
    e.preventDefault();
    const [dx, dy] = directions[e.key];
    const start = keyboard || (session.seat === 1 ? state.board.north : state.board.south);
    const max = tool === "move" ? 8 : 7;
    const bound = value => Math.max(0, Math.min(max, value));
    keyboard = { x: bound(start.x + dx), y: bound(start.y + dy) };
    hover = null; draw();
  }
  if (e.key === "Enter" || e.key === " ") { e.preventDefault(); playAt(keyboard); }
});
document.addEventListener("keydown", e => {
  if (e.target instanceof HTMLInputElement || e.altKey || e.ctrlKey || e.metaKey) return;
  const value = { 1: "move", 2: "h", 3: "v" }[e.key];
  if (value) setTool(value);
});
for (const button of tools) button.addEventListener("click", () => setTool(button.dataset.tool));
element("solo").onclick = () => enter({ type: "create", mode: "solo" });
element("online").onclick = () => enter({ type: "create", mode: "online" });
element("join-form").onsubmit = e => {
  e.preventDefault();
  const room = element("room-code").value.trim().toUpperCase();
  if (/^[A-Z2-9]{6}$/.test(room)) enter({ type: "join", room });
  else notice("Введи шестизначный код комнаты.");
};
element("exit").onclick = () => { send({ type: "leave" }); reset(); notice(); };
element("copy").onclick = async () => {
  const url = new URL(location.href);
  url.searchParams.set("room", session.room);
  try {
    await navigator.clipboard.writeText(url);
    element("copy").textContent = "Скопировано";
    setTimeout(() => { element("copy").textContent = "Копировать ссылку"; }, 1500);
  } catch {
    window.prompt("Ссылка на комнату", url.toString());
  }
};

new ResizeObserver(() => {
  const size = Math.round(canvas.getBoundingClientRect().width * (devicePixelRatio || 1));
  canvas.width = canvas.height = size;
  draw();
}).observe(canvas);
connect();
