import { mkdtempSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { join } from "path";

// For test.use(): the browser plays these pictures as the camera, one a second, over and over.
// Each picture is a single shade, from 0 (black) to 255 (white).
export function camera(shades: number[]) {
  const size = 320;
  const pictures = shades.flatMap((shade) => [
    Buffer.from("FRAME\n"),
    Buffer.alloc(size * size, shade),
    Buffer.alloc((size * size) / 2, 128),
  ]);
  const file = join(mkdtempSync(join(tmpdir(), "camera-")), "camera.y4m");
  writeFileSync(file, Buffer.concat([Buffer.from(`YUV4MPEG2 W${size} H${size} F1:1 Ip A1:1 C420\n`), ...pictures]));
  return {
    permissions: ["camera"],
    launchOptions: {
      args: [
        "--use-fake-ui-for-media-stream",
        "--use-fake-device-for-media-stream",
        `--use-file-for-fake-video-capture=${file}`,
      ],
    },
  };
}
