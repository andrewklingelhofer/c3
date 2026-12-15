// Regenerate the static preview with pnpm exec tsx scripts/social-image.tsx from web/.
import React from "react";
import { writeFile } from "node:fs/promises";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { ImageResponse } from "next/og";

export const alt = "Otoni · Run your Mac from your pocket.";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

function Waveform() {
  return (
    <svg width="1200" height="630" viewBox="0 0 1200 630" style={{ position: "absolute", left: 0, top: 0 }}>
      {Array.from({ length: 121 }, (_, i) => {
        const x = i * 10;
        const distance = Math.min(x, 1200 - x);
        const pulse = (center: number, spread: number) => Math.exp(-(((distance - center) / spread) ** 2));
        const height = 5 + (148 * pulse(28, 47) + 255 * pulse(132, 34) + 77 * pulse(203, 30)) *
          (0.68 + 0.32 * Math.cos(i * 1.43));
        return (
          <rect key={i} x={x - 2.5} y={269 - height / 2} width={5} height={height} rx={2.5}
            fill={x < 600 ? "#859f77" : "#8197ac"} opacity={Math.max(0, 1 - distance / 308)} />
        );
      })}
    </svg>
  );
}

export default async function OpengraphImage() {
  const [logo, medium, semibold] = await Promise.all([
    readFile(join(process.cwd(), "public/logo.png")),
    readFile(join(process.cwd(), "node_modules/@fontsource/geist/files/geist-latin-500-normal.woff")),
    readFile(join(process.cwd(), "node_modules/@fontsource/geist/files/geist-latin-600-normal.woff")),
  ]);

  return new ImageResponse(
    <div style={{
      ...size, display: "flex", flexDirection: "column", alignItems: "center",
      justifyContent: "center", backgroundColor: "#f6f4ee", color: "#19221e", fontFamily: "Geist",
    }}>
      <Waveform />
      <div style={{ display: "flex", alignItems: "center", height: 194, paddingRight: 14 }}>
        {/* eslint-disable-next-line @next/next/no-img-element -- Rendered by ImageResponse, never sent as HTML. */}
        <img src={`data:image/png;base64,${logo.toString("base64")}`} alt="" width={178} height={178} />
        <div style={{ marginLeft: 24, fontSize: 156, fontWeight: 600, letterSpacing: -8 }}>Otoni</div>
      </div>
      <div style={{ display: "flex", marginTop: 30, fontWeight: 500, fontSize: 46, letterSpacing: -1.9 }}>
        <span>Run your Mac</span>
        <span style={{ marginLeft: 11, color: "#5a7052" }}>from your pocket.</span>
      </div>
    </div>,
    {
      ...size,
      fonts: [
        { name: "Geist", data: medium, weight: 500 },
        { name: "Geist", data: semibold, weight: 600 },
      ],
    },
  );
}

async function generate() {
  const image = await OpengraphImage();
  await writeFile("src/app/opengraph-image.png", new Uint8Array(await image.arrayBuffer()));
  await writeFile("src/app/opengraph-image.alt.txt", alt + "\n");
}

void generate();
