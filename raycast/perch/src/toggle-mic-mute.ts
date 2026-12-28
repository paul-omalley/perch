import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["audio", "toggle-mute"], "Toggle Microphone Mute");
}
