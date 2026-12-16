/**
 * The homepage copy. The page, its structured data and /llms.txt all read from here,
 * so search engines and AI assistants always see what visitors see.
 */

export const STEPS = [
  { title: "Say it", body: "Tap and talk on your iPhone, from the couch, the car or across town." },
  { title: "Your Mac moves", body: "C3 sends your request to Skydive on your Mac to open apps, click and type." },
  { title: "Stop anytime", body: "Tap Stop to interrupt Skydive on your Mac." },
];

export const POINTS = [
  { title: "Connect on your terms", body: "Start on the same Wi-Fi network. Configure Tailscale or a relay for remote access." },
  { title: "Watch it work", body: "A live view of your Mac on your phone, so you always know what it’s doing." },
  { title: "Pair by QR code", body: "Scan the code on your Mac with C3 on your iPhone, then approve the device on your Mac." },
];

export const FAQ = [
  {
    q: "What is C3?",
    a: "C3 is an independent app for controlling your own Mac from an iPhone or iPad. Voice commands use Skydive on your Mac. C3 is not affiliated with or endorsed by OpenAI.",
  },
  {
    q: "What does it work on?",
    a: "You need a Mac running macOS 26 or later and an iPhone or iPad running iOS or iPadOS 26 or later.",
  },
  {
    q: "Does it work when I’m away from home?",
    a: "Yes, with Tailscale, a tunnel or a configured relay. Test the connection before leaving home.",
  },
  {
    q: "Can you see my screen or hear what I say?",
    a: "C3 encrypts the connection between your paired devices. Voice commands reach Skydive on your Mac and are subject to its data practices.",
  },
];
