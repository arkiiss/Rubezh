import assert from "node:assert/strict";
import { chromium } from "playwright";

const url = process.env.TEST_URL || "http://127.0.0.1:8080";
const browser = await chromium.launch({
  executablePath: process.env.CHROMIUM || undefined,
  headless: true,
  args: ["--no-sandbox"]
});

async function canvasClick(page, x, y, wall = false) {
  const board = page.locator("#board");
  const box = await board.boundingBox();
  const scale = box.width / 614;
  const offset = wall ? 58 : 27;
  await board.click({ position: { x: (32 + 62 * x + offset) * scale, y: (32 + 62 * y + offset) * scale } });
}

try {
  const desktop = await browser.newContext({ viewport: { width: 1440, height: 1000 } });
  const mobile = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true });
  const a = await desktop.newPage();
  const b = await mobile.newPage();
  const faults = [];
  for (const page of [a, b]) page.on("pageerror", error => faults.push(error.message));

  await a.goto(url);
  await a.getByRole("button", { name: "Создать комнату" }).click();
  await a.getByText("Ждём соперника").waitFor();
  const room = await a.locator("#invite-code").textContent();
  await b.goto(url + "/?room=" + room);
  assert.equal(await b.locator("#room-code").inputValue(), room);
  await b.getByRole("button", { name: "Войти", exact: true }).click();
  await a.getByText("Твой ход").waitFor();
  await canvasClick(a, 4, 1);
  await b.getByText("Твой ход").waitFor();
  await b.getByRole("button", { name: "Стена ↔" }).click();
  await canvasClick(b, 3, 2, true);
  await a.getByText("Твой ход").waitFor();
  assert.equal(await a.locator("#south-walls").textContent(), "7");

  await b.reload();
  await b.getByText("Ход соперника").waitFor();
  assert.equal(await b.locator("#counter").textContent(), "ХОД 02");
  assert.equal(await b.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);

  await a.locator("#board").focus();
  await a.keyboard.press("ArrowDown");
  await a.keyboard.press("Enter");
  await b.getByText("Твой ход").waitFor();
  assert.equal(await b.locator("#counter").textContent(), "ХОД 03");

  await a.getByRole("button", { name: "В меню" }).click();
  await a.getByRole("button", { name: "Играть с ботом" }).click();
  await a.getByText("Твой ход").waitFor();
  await canvasClick(a, 4, 1);
  await a.getByText("ХОД 02").waitFor();
  await a.getByText("Твой ход").waitFor();
  assert.deepEqual(faults, []);
  if (process.env.SCREENSHOT) await a.screenshot({ path: process.env.SCREENSHOT });
  console.log("Browser UI: mobile and desktop rooms, Canvas step and wall, keyboard, reload and solo passed");
} finally {
  await browser.close();
}
