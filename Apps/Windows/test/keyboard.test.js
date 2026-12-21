const { test } = require('node:test');
const assert = require('node:assert/strict');
const { macInput } = require('../keys.mjs');
const { shortcutFilter } = require('../shortcuts');

const named = (key, ...modifiers) => ({ key: { key: { named: { _0: key } }, modifiers } });
const char = (key, ...modifiers) => ({ key: { key: { character: { _0: key } }, modifiers } });

test('the focused Mac receives function keys and printable shortcuts without changing normal typing', () => {
  assert.deepEqual(macInput({ key: 'F11' }), named('f11'));
  assert.deepEqual(macInput({ key: '!', code: 'Digit1', ctrlKey: true, shiftKey: true }),
    char('1', 'command', 'shift'));
  assert.deepEqual(macInput({ key: 'C', shiftKey: true }), { text: { _0: 'C', submit: false } });
  assert.deepEqual(macInput({ key: '@', ctrlKey: true, altKey: true, altGraph: true }),
    { text: { _0: '@', submit: false } });
  assert.equal(macInput({ key: 'Control' }), null);
});

test('Windows chords are consumed once and ordinary keys stay with the editor', () => {
  const sent = [];
  const filter = shortcutFilter(e => sent.push(macInput(e)), vk => String.fromCharCode(vk));
  assert.equal(filter(0x41, true), false);
  assert.ok(filter(0x2C, true));
  assert.ok(filter(0x2C, false));
  for (const [modifier, key] of [[0x5B, 0x20], [0xA4, 9], [0xA4, 0x73], [0xA2, 0x1B], [0x5C, 0x44]]) {
    assert.ok(filter(modifier, true));
    assert.ok(filter(key, true));
    assert.ok(filter(modifier, false));
    assert.ok(filter(key, false));
  }
  assert.deepEqual(sent, [named('space', 'command'), named('tab', 'option'), named('f4', 'option'),
    named('escape', 'command'), char('d', 'command')]);
  assert.equal(filter(0x44, true), false);
});

test('left and right modifiers, repeated keys, AltGr and the local release chord', () => {
  const sent = [];
  const filter = shortcutFilter(e => sent.push(e), (_, __, altGraph) => altGraph ? '@' : '2');
  filter(0xA2, true);
  filter(0xA3, true);
  filter(0xA2, false);
  filter(0x32, true, true);
  filter(0x32, true, true);
  filter(0xA3, false);
  assert.equal(filter(0x32, true), true);
  filter(0x32, false);
  assert.deepEqual(sent.map(macInput), [char('2', 'command', 'shift'), char('2', 'command', 'shift')]);
  filter(0xA2, true);
  filter(0xA5, true);
  filter(0x32, true);
  assert.deepEqual(macInput(sent.at(-1)), { text: { _0: '@', submit: false } });
  filter(0x24, true);
  assert.ok(sent.at(-1).ctrlKey && sent.at(-1).altKey && sent.at(-1).key === 'Home');
});

const { EventEmitter } = require('node:events');
const { keyboard } = require('../keyboard');

test('only the live, focused session can deliver a shortcut, including after a rapid focus change', () => {
  const win = new EventEmitter(), worker = new EventEmitter();
  let focused = true, connected = false, active;
  win.isDestroyed = () => false;
  win.isFocused = () => focused;
  win.getNativeWindowHandle = () => Buffer.alloc(8);
  win.webContents = new EventEmitter();
  win.webContents.isFocused = () => focused;
  worker.unref = () => {};
  const events = [];
  const enable = keyboard(win, () => connected, (_, message) => events.push(message),
    ({ workerData }) => { active = workerData.active; return worker; });
  const key = id => worker.emit('message', { id, event: { key: 'Tab', metaKey: true } });
  enable(1);
  assert.equal(active[0], 0);
  connected = true;
  enable(2);
  key(2);
  focused = false;
  key(2);
  win.emit('blur');
  assert.equal(active[0], 0);
  focused = true;
  enable(3);
  key(2);
  key(3);
  win.webContents.emit('blur');
  assert.equal(active[0], 0);
  enable(4);
  connected = false;
  key(4);
  enable(0);
  assert.equal(active[0], 0);
  assert.deepEqual(events.map(e => e.id), [2, 3]);
  connected = true;
  enable(5);
  worker.emit('error', new Error('Native hook unavailable'));
  assert.equal(active[0], 0);
  assert.deepEqual(events.at(-1), { id: 5 });
  win.emit('closed');
  assert.equal(active[0], -1);
});
