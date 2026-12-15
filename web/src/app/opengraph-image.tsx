import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { ImageResponse } from "next/og";

export const alt = "Otoni · Talk to your Mac. It does the rest.";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

export default async function OpengraphImage() {
  const pebbles = await readFile(join(process.cwd(), "public/pebbles.png"));
  const src = `data:image/png;base64,${pebbles.toString("base64")}`;

  return new ImageResponse(
    (
      <div
        style={{
          width: "100%",
          height: "100%",
          display: "flex",
          alignItems: "center",
          justifyContent: "space-between",
          padding: "0 90px",
          background: "#f9f4ee",
          backgroundImage:
            "radial-gradient(circle at 15% 10%, rgba(214,223,201,.9), transparent 45%), radial-gradient(circle at 90% 90%, rgba(201,215,230,.8), transparent 45%)",
          color: "#1d2520",
          fontFamily: "sans-serif",
        }}
      >
        <div style={{ display: "flex", flexDirection: "column" }}>
          <div style={{ fontSize: 34, fontWeight: 600, color: "#545d55" }}>Otoni</div>
          <div style={{ display: "flex", flexDirection: "column", marginTop: 28, fontSize: 88, lineHeight: 1, letterSpacing: -4, fontWeight: 600 }}>
            <span>Talk to your Mac.</span>
            <span style={{ color: "#7b8f68" }}>It does the rest.</span>
          </div>
          <div style={{ marginTop: 36, fontSize: 26, color: "#8a9088" }}>Private beta for iPhone and Mac · otoni.app</div>
        </div>
        <img src={src} width={380} height={380} alt="" style={{ borderRadius: 80 }} />
      </div>
    ),
    size,
  );
}
