import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["focus-dim", "toggle"], "Toggle Focus Dim");
}
