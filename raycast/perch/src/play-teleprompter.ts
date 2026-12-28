import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["teleprompter", "toggle-play"], "Play or Pause Teleprompter");
}
