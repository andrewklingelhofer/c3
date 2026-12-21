// Sharp and Balanced match OtoniCore's sharpVideo and socketVideo presets.
const video = { codec: 'h264', maxFramesPerSecond: 30, window: 6, jpegQuality: 0.5, adaptive: true };

export const streams = {
  sharp: {
    label: 'Sharp · H.264',
    request: { ...video, maxLongEdge: 2560, bitrateKbps: 8000 },
  },
  maximum: {
    label: 'Maximum · H.264',
    request: { ...video, maxLongEdge: 2560, bitrateKbps: 12000, adaptive: false },
  },
  balanced: {
    label: 'Balanced · H.264',
    request: { ...video, maxLongEdge: 1600, bitrateKbps: 2500 },
  },
  jpeg: {
    label: 'JPEG snapshots',
    request: { codec: 'jpeg', maxLongEdge: 1920, jpegQuality: 0.84, maxFramesPerSecond: 10, window: 1 },
  },
};
