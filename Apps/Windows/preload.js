const { contextBridge, ipcRenderer } = require('electron');

contextBridge.exposeInMainWorld('c3', {
  onEvent: handler => ipcRenderer.on('event', (_, type, data) => handler(type, data)),
  connect: options => ipcRenderer.send('command', 'connect', options),
  disconnect: () => ipcRenderer.send('command', 'disconnect'),
  forget: id => ipcRenderer.send('command', 'forget', id),
  session: message => ipcRenderer.send('command', 'session', message),
  keyboard: id => ipcRenderer.send('command', 'keyboard', id),
  fullscreen: () => ipcRenderer.send('command', 'fullscreen'),
  init: () => ipcRenderer.send('command', 'init'),
});
