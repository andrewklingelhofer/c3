// Only active while the live canvas owns keyboard focus. Leave ordinary text,
// dead keys and composition with Chromium. The Mac protocol sends whole chords.
const named = new Map([
  [8, 'Backspace'], [9, 'Tab'], [13, 'Enter'], [27, 'Escape'], [32, ' '],
  [33, 'PageUp'], [34, 'PageDown'], [35, 'End'], [36, 'Home'], [37, 'ArrowLeft'],
  [38, 'ArrowUp'], [39, 'ArrowRight'], [40, 'ArrowDown'], [46, 'Delete'],
]);
const modifiers = new Set([0x5B, 0x5C, 0xA2, 0xA3, 0xA4, 0xA5]);

function shortcutFilter(send, character) {
  const held = new Set();
  const consumed = new Set();
  return (vk, down, shiftKey = false, scan = 0) => {
    if (modifiers.has(vk)) {
      if (!down) return held.delete(vk);
      held.add(vk);
      return true;
    }
    if (!down) return consumed.delete(vk);
    // A repeat after releasing the modifier must not start typing plain text.
    // Print Screen can launch the local snipping UI on key-up. It has no
    // Mac key in the protocol, so consume both edges while controlling.
    if (vk === 0x2C) {
      consumed.add(vk);
      return true;
    }
    if (!held.size) return consumed.has(vk);
    if (vk === 0xA0 || vk === 0xA1) return false; // Shift
    consumed.add(vk);
    const ctrlKey = held.has(0xA2) || held.has(0xA3);
    const metaKey = held.has(0x5B) || held.has(0x5C);
    const altKey = held.has(0xA4) || held.has(0xA5);
    const fixed = named.get(vk) || (vk >= 0x70 && vk <= 0x7B && 'F' + (vk - 0x6F));
    const altGraph = !fixed && !metaKey && ctrlKey && held.has(0xA5) && character(vk, scan, true, shiftKey);
    const key = fixed || altGraph || character(vk, scan, false, false);
    if (key) send({ key, ctrlKey, metaKey, altKey, shiftKey, altGraph: !!altGraph });
    return true;
  };
}

module.exports = { shortcutFilter };
