import { $, receive, setFullscreen, shortcut, showViewer, stopStream } from './viewer.js';

let scanning = false;
let attempt = 0;

function stopCamera() {
  scanning = false;
  $('camera').srcObject?.getTracks().forEach(track => track.stop());
  $('camera').srcObject = null;
  $('camera').hidden = true;
}

function pending(text) {
  $('error').textContent = '';
  $('pair').hidden = $('saved').hidden = true;
  $('pending').hidden = false;
  $('status').textContent = text;
}

function home(error = '') {
  attempt++;
  stopCamera();
  stopStream();
  $('remote').hidden = $('pending').hidden = true;
  $('home').hidden = $('pair').hidden = false;
  $('saved').hidden = !$('hosts').childElementCount;
  $('error').textContent = error;
}

function connect(options) {
  attempt++;
  stopCamera();
  $('link').value = '';
  pending('Connecting…');
  c3.connect({ ...options, tailscaleOnly: $('tailscale').checked });
}

function hosts(items) {
  $('hosts').replaceChildren();
  for (const host of items) {
    const row = document.createElement('div');
    row.className = 'row';
    const name = document.createElement('strong');
    name.textContent = host.name;
    const open = document.createElement('button');
    open.textContent = 'Connect';
    open.className = 'primary';
    open.onclick = () => connect({ id: host.id });
    const forget = document.createElement('button');
    forget.textContent = 'Forget';
    forget.onclick = () => {
      if (confirm('Forget ' + host.name + ' on this PC? To revoke access, also remove this PC in C3 on the Mac.')) {
        c3.forget(host.id);
      }
    };
    row.append(name, open, forget);
    $('hosts').append(row);
  }
  $('saved').hidden = !items.length || !$('pending').hidden;
}

function qr(source, width, height) {
  const scale = Math.min(1, 1600 / Math.max(width, height));
  const canvas = new OffscreenCanvas(Math.round(width * scale), Math.round(height * scale));
  const context = canvas.getContext('2d');
  context.drawImage(source, 0, 0, canvas.width, canvas.height);
  const pixels = context.getImageData(0, 0, canvas.width, canvas.height);
  return jsQR(pixels.data, pixels.width, pixels.height, { inversionAttempts: 'dontInvert' })?.data;
}

$('scan').onclick = async () => {
  const id = ++attempt;
  scanning = true;
  pending('Point the camera at the code on your Mac.');
  const camera = $('camera');
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ video: { width: { ideal: 1280 } }, audio: false });
    if (id !== attempt) return stream.getTracks().forEach(track => track.stop());
    camera.srcObject = stream;
    camera.hidden = false;
    await camera.play();
    while (id === attempt && scanning) {
      const link = qr(camera, camera.videoWidth, camera.videoHeight);
      if (link) return connect({ link });
      await new Promise(resolve => setTimeout(resolve, 200));
    }
  } catch {
    if (id === attempt) home('Camera unavailable. Allow camera access or open a QR image.');
  }
};
$('open').onclick = () => $('file').click();
$('file').onchange = async () => {
  const file = $('file').files[0];
  if (!file) return;
  $('file').value = '';
  const id = ++attempt;
  pending('Reading image…');
  try {
    const image = await createImageBitmap(file);
    const link = qr(image, image.width, image.height);
    image.close();
    if (!link) throw new Error();
    if (id === attempt) connect({ link });
  } catch {
    if (id === attempt) home('No code found. Try a clear screenshot cropped around the QR code.');
  }
};
$('linkForm').onsubmit = e => {
  e.preventDefault();
  connect({ link: $('link').value.trim() });
};
$('cancel').onclick = () => {
  c3.disconnect();
  home();
};
c3.onEvent((type, data) => {
  switch (type) {
    case 'hosts': hosts(data); break;
    case 'status': pending(data); break;
    case 'connected': showViewer(data); break;
    case 'shortcut': shortcut(data); break;
    case 'fullscreen': setFullscreen(data); break;
    case 'message': receive(data); break;
    case 'closed': home(data); break;
  }
});
c3.init();
