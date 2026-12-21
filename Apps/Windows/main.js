const { app, BrowserWindow, ipcMain, safeStorage, Menu } = require('electron');
const { readFileSync, writeFileSync, renameSync } = require('node:fs');
const { hostname } = require('node:os');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { parseInvite, newIdentity } = require('./protocol');
const { keyboard } = require('./keyboard');
const { Connection } = require('./connection');

const page = path.join(__dirname, 'index.html');
let connection;
let captureKeys;
let profile;
let file;
let win;
let writing = Promise.resolve();

async function save(next) {
  const encrypted = await safeStorage.encryptStringAsync(JSON.stringify(next));
  writeFileSync(file + '.tmp', encrypted, { mode: 0o600 });
  renameSync(file + '.tmp', file);
  profile = next;
}

// Serialize edits so a quick disconnect or another pairing cannot overwrite a pending save.
function editHosts(update) {
  const result = writing.then(() => save({ ...profile, hosts: update(profile.hosts) }));
  writing = result.catch(() => {});
  return result;
}

async function load() {
  if (!await safeStorage.isAsyncEncryptionAvailable()) throw new Error('Storage unavailable');
  file = path.join(app.getPath('userData'), 'devices.bin');
  try {
    const { result } = await safeStorage.decryptStringAsync(readFileSync(file));
    profile = JSON.parse(result);
  } catch (e) {
    if (e.code !== 'ENOENT') throw e;
    await save({ identity: newIdentity(), hosts: [] });
  }
}

function send(type, data) {
  if (!win.isDestroyed()) win.webContents.send('event', type, data);
}

function list() {
  send('hosts', profile.hosts.map(({ id, name }) => ({ id, name })));
}

function connect({ link, id, tailscaleOnly }) {
  if (connection) return;
  if (!profile) return send('closed', 'Cannot access the protected C3 profile. Restart C3.');
  let target;
  try {
    target = link ? parseInvite(link) : { host: profile.hosts.find(h => h.id === id) };
  } catch (error) {
    return send('closed', error.message);
  }
  const { host } = target;
  if (!host) return send('closed', 'Pair with your Mac first.');
  const saved = profile.hosts.find(h => h.id === host.id);
  if (saved && saved.key !== host.key) {
    return send('closed', 'This Mac’s key changed. Verify it and forget the old pairing before replacing it.');
  }
  const session = new Connection(async (type, data) => {
    if (type === 'closed') {
      captureKeys?.(0);
      connection = null;
      if (win.isFullScreen()) win.setFullScreen(false);
    }
    if (type === 'connected' && target.pairing) {
      // Persist only after receiving authenticated hostInfo. Never store the invite.
      delete target.pairing;
      try {
        await editHosts(hosts => [host, ...hosts.filter(h => h.id !== host.id)]);
        list();
      } catch {
        if (connection === session) session.close('Could not save this pairing under your user account.');
        return;
      }
      if (connection !== session) return;
    }
    send(type, data);
  });
  connection = session;
  session.connect(target, profile.identity, hostname().slice(0, 40), tailscaleOnly);
}

async function start() {
  Menu.setApplicationMenu(null);
  win = new BrowserWindow({
    width: 1180, height: 780, minWidth: 760, minHeight: 540,
    icon: path.join(__dirname, 'brand-mark.png'), backgroundColor: '#f5f9fa',
    webPreferences: {
      preload: path.join(__dirname, 'preload.js'), sandbox: true,
      contextIsolation: true, nodeIntegration: false, devTools: !app.isPackaged,
    },
  });
  const contents = win.webContents;
  if (process.platform === 'win32') captureKeys = keyboard(win, () => connection?.ready, send);
  win.on('enter-full-screen', () => send('fullscreen', true));
  win.on('leave-full-screen', () => send('fullscreen', false));
  const local = frame => frame === contents.mainFrame && frame.url === pathToFileURL(page).href;
  contents.setWindowOpenHandler(() => ({ action: 'deny' }));
  contents.on('will-navigate', e => e.preventDefault());
  contents.session.setPermissionRequestHandler((wc, permission, reply, details) => {
    reply(wc === contents && local(wc.mainFrame) && permission === 'media' &&
      details.mediaTypes?.length === 1 && details.mediaTypes[0] === 'video');
  });
  contents.on('render-process-gone', () => win.close());
  win.on('close', () => connection?.close());
  ipcMain.on('command', async (event, command, data) => {
    if (!local(event.senderFrame)) return;
    switch (command) {
      case 'init':
        if (profile) list();
        else send('closed', 'Could not read the protected C3 profile. Check your Windows account.');
        break;
      case 'connect': connect(data); break;
      case 'disconnect': connection?.close(); break;
      case 'forget':
        if (connection || !profile) return;
        try {
          await editHosts(hosts => hosts.filter(h => h.id !== data));
          list();
        } catch { send('closed', 'Could not update the protected C3 profile.'); }
        break;
      case 'session': connection?.send(data); break;
      case 'keyboard': captureKeys?.(data); break;
      case 'fullscreen': win.setFullScreen(!win.isFullScreen()); break;
    }
  });
  try { await load(); } catch { profile = null; }
  if (!win.isDestroyed()) await win.loadFile(page);
}

if (!app.requestSingleInstanceLock()) app.quit();
else {
  app.on('second-instance', () => { win?.restore(); win?.focus(); });
  app.whenReady().then(start);
}
