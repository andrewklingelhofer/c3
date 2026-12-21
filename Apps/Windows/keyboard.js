const { Worker } = require('node:worker_threads');
const path = require('node:path');

function keyboard(win, connected, send, makeWorker = options =>
  new Worker(path.join(__dirname, 'keyboard-worker.js'), options)) {
  const active = new Int32Array(new SharedArrayBuffer(4));
  let failed = false;
  const running = () => connected() && !win.isDestroyed() && win.isFocused() && win.webContents.isFocused();
  const set = id => {
    Atomics.store(active, 0, id);
    Atomics.notify(active, 0);
  };
  const stop = () => set(0);
  const unavailable = () => {
    failed = true;
    const id = Atomics.load(active, 0);
    if (id > 0) {
      stop();
      send('shortcut', { id });
    }
  };
  try {
    const hwnd = win.getNativeWindowHandle().readBigUInt64LE();
    const worker = makeWorker({ workerData: { active, hwnd } });
    worker.on('message', message => {
      if (message.id === Atomics.load(active, 0) && running()) send('shortcut', message);
    });
    worker.on('error', unavailable);
    worker.on('exit', unavailable);
    worker.unref();
  } catch {
    unavailable();
  }

  win.on('blur', stop);
  win.on('hide', stop);
  win.on('minimize', stop);
  win.on('unresponsive', stop);
  win.on('closed', () => set(-1));
  win.webContents.on('blur', stop);
  win.webContents.on('did-start-navigation', stop);
  win.webContents.on('render-process-gone', stop);
  return id => {
    if (!Number.isInteger(id) || id <= 0 || id > 0x7fffffff || !running()) return stop();
    if (failed) return send('shortcut', { id });
    set(id);
  };
}

module.exports = { keyboard };
