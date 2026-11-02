import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["auto-hide-cursor", "toggle"], "Toggle Auto Hide Cursor");
}
