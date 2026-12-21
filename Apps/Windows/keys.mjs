const symbolKeys = {
  Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']', Backslash: '\\', Semicolon: ';',
  Quote: "'", Backquote: '`', Comma: ',', Period: '.', Slash: '/',
};

// With Shift held, Windows reports the "1" key as "!". The Mac looks shortcuts up by the unshifted key.
export function shortcutCharacter({ key, code, shiftKey }) {
  const unshifted = shiftKey && (/^Digit(\d)$/.exec(code)?.[1] ?? symbolKeys[code]);
  return unshifted || key.toLowerCase();
}

const namedKeys = {
  Escape: 'escape', Enter: 'return', Tab: 'tab', ' ': 'space', Backspace: 'delete', Delete: 'forwardDelete',
  ArrowUp: 'up', ArrowDown: 'down', ArrowLeft: 'left', ArrowRight: 'right',
  Home: 'home', End: 'end', PageUp: 'pageUp', PageDown: 'pageDown',
};

// Both Chromium and the Windows shortcut filter use the same Mac wire format.
export function macInput(e) {
  const named = namedKeys[e.key] || (/^F([1-9]|1[0-2])$/.test(e.key) && e.key.toLowerCase());
  if (!named && [...e.key].length !== 1) return null;
  const modifiers = [];
  if (e.ctrlKey || e.metaKey) modifiers.push('command');
  if (e.altKey) modifiers.push('option');
  if (!named && (!modifiers.length || e.altGraph)) return { text: { _0: e.key, submit: false } };
  if (e.shiftKey) modifiers.push('shift');
  const key = named ? { named: { _0: named } } : { character: { _0: shortcutCharacter(e) } };
  return { key: { key, modifiers } };
}
