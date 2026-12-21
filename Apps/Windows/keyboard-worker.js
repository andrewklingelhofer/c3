// Keep the Windows message pump off the Electron thread. There is no hook
// while idle. Clearing the shared id makes pending callbacks pass through
// immediately, even before this thread wakes up to remove the hook.
const { parentPort, workerData: { active, hwnd } } = require('node:worker_threads');
const koffi = require('koffi');
const { shortcutFilter } = require('./shortcuts');

const user = koffi.load('user32.dll');
const kernel = koffi.load('kernel32.dll');
const procedure = koffi.proto('intptr_t __stdcall KeyboardProc(int code, uintptr_t message, void *data)');
const install = user.func('uintptr_t SetWindowsHookExW(int, KeyboardProc *, uintptr_t, uint32_t)');
const remove = user.func('int UnhookWindowsHookEx(uintptr_t)');
const next = user.func('intptr_t CallNextHookEx(uintptr_t, int, uintptr_t, void *)');
const foreground = user.func('uintptr_t GetForegroundWindow()');
const windowThread = user.func('uint32_t GetWindowThreadProcessId(uintptr_t, void *)');
const layout = user.func('uintptr_t GetKeyboardLayout(uint32_t)');
const keyState = user.func('int16_t GetAsyncKeyState(int)');
const translate = user.func('int ToUnicodeEx(uint32_t, uint32_t, const uint8_t *, _Out_ uint16_t *, int, uint32_t, uintptr_t)');
const wait = user.func('uint32_t MsgWaitForMultipleObjectsEx(uint32_t, void *, uint32_t, uint32_t, uint32_t)');
const peek = user.func('int PeekMessageW(_Out_ void *, uintptr_t, uint32_t, uint32_t, uint32_t)');
const moduleHandle = kernel.func('uintptr_t GetModuleHandleW(void *)')(null);
const threadId = windowThread(hwnd, null);

function character(vk, scan, altGraph, shift) {
  // Translate shortcuts using C3's layout without disturbing dead-key state.
  const state = Buffer.alloc(256);
  if (shift) state[0x10] = 0x80;
  if (altGraph) state[0x11] = state[0x12] = 0x80;
  const text = Buffer.alloc(8);
  const count = translate(vk, scan, state, text, 4, 4, layout(threadId));
  if (count <= 0 || count > 4) return null;
  const value = text.toString('utf16le', 0, count * 2);
  return [...value].length === 1 && value >= ' ' ? value : null;
}

function capture(id) {
  const filter = shortcutFilter(event => parentPort.postMessage({ id, event }), character);
  const current = () => Atomics.load(active, 0) === id && BigInt(foreground()) === hwnd;
  const callback = koffi.register((code, message, data) => {
    if (code === 0 && current()) {
      const vk = koffi.decode(data, 'uint32_t');
      const down = message === 0x100 || message === 0x104; // WM_KEYDOWN, WM_SYSKEYDOWN
      if (filter(vk, down, keyState(0x10) < 0, koffi.decode(data, 4, 'uint32_t'))) return 1;
    }
    return next(0, code, message, data);
  }, koffi.pointer(procedure));
  const hook = install(13, callback, moduleHandle, 0); // WH_KEYBOARD_LL
  try {
    if (!hook) throw new Error('Windows keyboard capture unavailable');
    const msg = Buffer.alloc(48);
    while (current()) {
      // PeekMessage dispatches sent hook callbacks. Bound the wait so a
      // disconnect with no further input also tears down the hook.
      if (wait(0, null, 50, 0x04ff, 4) === 0xffffffff) throw new Error('Keyboard wait failed');
      peek(msg, 0, 0, 0, 1);
    }
  } finally {
    if (hook) remove(hook);
    koffi.unregister(callback);
  }
}

for (;;) {
  const id = Atomics.load(active, 0);
  if (id < 0) break;
  if (id > 0) capture(id);
  Atomics.wait(active, 0, id);
}
