const symbolKeys = {
  Minus: '-', Equal: '=', BracketLeft: '[', BracketRight: ']', Backslash: '\\', Semicolon: ';',
  Quote: "'", Backquote: '`', Comma: ',', Period: '.', Slash: '/',
};

// With Shift held, Windows reports the "1" key as "!". The Mac looks shortcuts up by the unshifted key.
export function shortcutCharacter({ key, code, shiftKey }) {
  const unshifted = shiftKey && (/^Digit(\d)$/.exec(code)?.[1] ?? symbolKeys[code]);
  return unshifted || key.toLowerCase();
}
