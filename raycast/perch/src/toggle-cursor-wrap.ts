import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["cursor-wrap", "toggle"], "Toggle Cursor Wrap");
}
