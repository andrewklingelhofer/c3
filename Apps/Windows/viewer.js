import { streams } from './streams.mjs';
import { macInput } from './keys.mjs';

export const $ = id => document.getElementById(id);
const surface = $('screen');
const ctx = surface.getContext('2d', { alpha: false });
const send = message => c3.session(message);
const input = event => send({ input: { _0: event } });
const ack = () => send({ frameAck: {} });
let decoder, firstFrameTimer, streamId = 0, barrier, ready = false, activeCodec;
let pressed, position;

for (const [id, { label, request }] of Object.entries(streams)) {
  const rate = request.bitrateKbps ? (request.bitrateKbps / 1000) + ' Mbps target' : 'JPEG';
  const detail = request.maxLongEdge + ' px long edge · ' + rate + (request.adaptive ? ' · adaptive' : '');
  for (const select of [$('mode'), $('codec')]) {
    const option = new Option(label, id);
    option.title = detail;
    select.add(option);
  }
}

function rememberQuality(value) {
  $('mode').value = value;
  localStorage.setItem('streamQuality', value);
}

const savedQuality = localStorage.getItem('streamQuality');
$('mode').value = Object.hasOwn(streams, savedQuality) ? savedQuality : 'sharp';
$('mode').onchange = () => rememberQuality($('mode').value);

export function stopStream() {
  release();
  ready = false;
  syncKeyboard();
  streamId++;
  barrier = null;
  clearTimeout(firstFrameTimer);
  if (decoder && decoder.state !== 'closed') decoder.close();
  decoder = null;
  ctx.clearRect(0, 0, surface.width, surface.height);
  $('resolution').textContent = '';
  $('waiting').hidden = false;
}

function startStream() {
  stopStream();
  const request = { ...streams[$('codec').value].request };
  activeCodec = request.codec;
  $('codec').title = $('codec').selectedOptions[0].title;
  if ($('display').value) request.displayId = Number($('display').value);
  // Wait for the ordered pong after startGlance to skip in-flight frames from the old display.
  barrier = -streamId;
  send({ startGlance: { _0: request } });
  input({ ping: { sentAt: barrier } });
  $('waiting').textContent = 'Waiting for the Mac’s screen…';
  firstFrameTimer = setTimeout(() => {
    if (activeCodec === 'h264') fallback();
    else $('waiting').textContent = 'No picture yet. Check Screen Recording permission on the Mac.';
  }, 8000);
  surface.focus();
}

function fallback() {
  // Some GPUs can decode the smaller H.264 stream. Leave the saved preference intact.
  const smaller = $('codec').value !== 'balanced' && 'VideoDecoder' in window;
  $('codec').value = smaller ? 'balanced' : 'jpeg';
  $('notice').textContent = smaller ? 'High-resolution video unavailable. Using Balanced.' : 'H.264 unavailable. Using JPEG.';
  startStream();
}

function draw(frame, width, height) {
  if (surface.width !== width || surface.height !== height) {
    surface.width = width;
    surface.height = height;
  }
  ctx.drawImage(frame, 0, 0, width, height);
  frame.close();
  if (!ready) $('resolution').textContent = width + ' × ' + height;
  clearTimeout(firstFrameTimer);
  if (!ready) {
    ready = true;
    syncKeyboard();
  }
  $('waiting').hidden = true;
}

async function jpeg(frame, id) {
  try {
    const image = await createImageBitmap(new Blob([Uint8Array.fromBase64(frame.jpeg)], { type: 'image/jpeg' }));
    if (id !== streamId) return image.close();
    draw(image, image.width, image.height);
  } catch {
    if (id === streamId) $('notice').textContent = 'Could not decode a JPEG frame.';
  } finally {
    if (id === streamId) ack();
  }
}

// The Mac sends AVCC samples, with raw SPS and PPS alongside each keyframe.
function video(chunk, id) {
  try {
    if (!decoder) {
      if (!chunk.keyframe) {
        ack();
        send({ requestKeyframe: {} });
        return;
      }
      const [sps, pps] = chunk.parameterSets.map(s => Uint8Array.fromBase64(s));
      const field = bytes => [bytes.length >> 8, bytes.length & 255, ...bytes];
      const profile = sps.slice(1, 4);
      decoder = new VideoDecoder({
        output(frame) {
          if (id !== streamId) return frame.close();
          draw(frame, frame.displayWidth, frame.displayHeight);
          ack();
        },
        error() { if (id === streamId) fallback(); },
      });
      decoder.configure({
        codec: 'avc1.' + profile.toHex(), optimizeForLatency: true,
        description: new Uint8Array([1, ...profile, 255, 225, ...field(sps), 1, ...field(pps)]),
      });
    }
    decoder.decode(new EncodedVideoChunk({
      type: chunk.keyframe ? 'key' : 'delta', timestamp: chunk.ptsMicros,
      data: Uint8Array.fromBase64(chunk.data),
    }));
  } catch { fallback(); }
}

export function receive(message) {
  const event = message.hostEvent?._0;
  if (event?.notice) $('notice').textContent = event.notice._0;
  if (barrier !== null) {
    if (event?.pong?.sentAt === barrier) barrier = null;
    return;
  }
  if (message.video && activeCodec === 'h264') video(message.video._0, streamId);
  if (message.frame && activeCodec === 'jpeg') jpeg(message.frame._0, streamId);
}

export function showViewer({ info, route }) {
  $('home').hidden = true;
  $('remote').hidden = false;
  $('name').textContent = info.hostName;
  $('route').textContent = route;
  $('notice').textContent = info.permissions.accessibility
    ? 'Enable Control to use your mouse and keyboard.' : 'Allow Accessibility on the Mac to control it.';
  $('control').checked = false;
  $('control').disabled = !info.permissions.accessibility;
  $('display').replaceChildren(new Option('Main display', ''));
  if (info.supportsDisplaySelection) {
    for (const d of info.displays) {
      if (d.isMain) $('display').options[0].textContent = d.name;
      else $('display').add(new Option(d.name, d.id));
    }
  }
  $('display').disabled = $('display').length === 1;
  $('codec').value = $('mode').value;
  startStream();
}

const tools = $('tools');
const handle = $('handle');

function setToolbar(open) {
  $('toolbar').inert = !open;
  handle.ariaExpanded = String(open);
  handle.title = handle.ariaLabel = open ? 'Hide controls' : 'Show controls';
  if (!open) surface.focus();
}

// Use the native window events so F11, the button and OS exits stay in sync.
export function setFullscreen(active) {
  $('remote').classList.toggle('fullscreen', active);
  $('full').ariaLabel = active ? 'Exit full screen' : 'Enter full screen';
  $('full').title = $('full').ariaLabel;
  setToolbar(!active);
}

// Capture keeps the entire pull gesture local, including release over the Mac.
let pullStart;
handle.onpointerdown = e => {
  if (!e.isPrimary || e.button !== 0) return;
  handle.setPointerCapture(e.pointerId);
  pullStart = e.clientY - tools.getBoundingClientRect().top;
  tools.classList.add('dragging');
};
handle.onpointermove = e => {
  if (!handle.hasPointerCapture(e.pointerId)) return;
  const y = Math.max(-tools.offsetHeight, Math.min(0, e.clientY - pullStart));
  tools.style.transform = 'translateY(' + y + 'px)';
};
handle.onlostpointercapture = () => {
  tools.classList.remove('dragging');
  tools.style.transform = '';
};
handle.onclick = () => setToolbar($('toolbar').inert);

$('display').onchange = startStream;
$('codec').onchange = () => {
  rememberQuality($('codec').value);
  $('notice').textContent = $('codec').selectedOptions[0].title;
  startStream();
};
$('disconnect').onclick = () => c3.disconnect();
$('full').onclick = () => { c3.fullscreen(); surface.focus(); };
$('control').onchange = () => {
  release();
  $('notice').textContent = $('control').checked ? 'Click the screen to type on your Mac.' : 'View only';
  surface.focus();
  syncKeyboard();
};
window.addEventListener('keydown', e => {
  if (e.key === 'F11' && !e.defaultPrevented && !$('remote').hidden) {
    e.preventDefault();
    if (!e.repeat) c3.fullscreen();
  }
});

function controlling() {
  return ready && $('control').checked && !$('remote').hidden;
}

// Map only the picture, excluding the black bars added by object-fit: contain.
function point(e) {
  const r = surface.getBoundingClientRect();
  const scale = Math.min(r.width / surface.width, r.height / surface.height);
  const x = 0.5 + (e.clientX - r.left - r.width / 2) / (surface.width * scale);
  const y = 0.5 + (e.clientY - r.top - r.height / 2) / (surface.height * scale);
  if (!pressed && (x < 0 || x > 1 || y < 0 || y > 1)) return null;
  const clamp = v => Math.min(1, Math.max(0, v));
  return { x: clamp(x), y: clamp(y) };
}

function release() {
  if (pressed) input({ pointerButton: { ...position, button: pressed, down: false } });
  pressed = null;
}

surface.oncontextmenu = e => e.preventDefault();
surface.onpointerdown = e => {
  if (!controlling() || !e.isPrimary || e.button > 2 || pressed) return;
  position = point(e);
  if (!position) return;
  e.preventDefault();
  surface.focus();
  surface.setPointerCapture(e.pointerId);
  pressed = ['left', 'middle', 'right'][e.button];
  input({ pointerButton: { ...position, button: pressed, down: true } });
};
surface.onpointermove = e => {
  if (!controlling() || !e.isPrimary) return;
  const p = point(e);
  if (!p) return;
  position = p;
  input({ pointerMove: p });
};
surface.onpointerup = e => {
  if (!pressed || !e.isPrimary) return;
  position = point(e);
  release();
};
surface.onlostpointercapture = surface.onpointercancel = window.onblur = release;
surface.onwheel = e => {
  if (!controlling() || !point(e)) return;
  e.preventDefault();
  const factor = e.deltaMode === 1 ? 16 : e.deltaMode === 2 ? surface.height : 1;
  input({ scroll: { dx: -e.deltaX * factor, dy: -e.deltaY * factor } });
};

// A new focus epoch also invalidates in-flight events from an old stream.
let epoch = 0, capture = 0;
function releaseKeyboard() {
  if (!capture) return;
  capture = 0;
  c3.keyboard(0);
}

function syncKeyboard() {
  const active = controlling() && document.hasFocus() && document.activeElement === surface;
  if (!active) return releaseKeyboard();
  if (capture) return;
  capture = ++epoch;
  c3.keyboard(capture);
}
surface.addEventListener('focus', syncKeyboard);
surface.addEventListener('blur', releaseKeyboard);
window.addEventListener('focus', syncKeyboard);
window.addEventListener('blur', releaseKeyboard);

function keydown(event) {
  if (!capture || !controlling() || !document.hasFocus() || document.activeElement !== surface) return;
  if (event.ctrlKey && event.altKey && event.key === 'Home') {
    release();
    $('control').checked = false;
    syncKeyboard();
    $('notice').textContent = 'View only. Enable Control to use the Mac again.';
    return;
  }
  const message = macInput(event);
  if (message) input(message);
}

export function shortcut({ id, event }) {
  if (!capture || id !== capture) return;
  if (!event) {
    $('notice').textContent = 'Windows may still handle system shortcuts.';
    return;
  }
  keydown(event);
}

surface.onkeydown = e => {
  if (!capture || e.isComposing || e.key === 'Dead' || e.key === 'Process') return;
  e.preventDefault();
  keydown({ key: e.key, code: e.code, ctrlKey: e.ctrlKey, metaKey: e.metaKey, altKey: e.altKey,
    shiftKey: e.shiftKey, altGraph: e.getModifierState('AltGraph') });
};
