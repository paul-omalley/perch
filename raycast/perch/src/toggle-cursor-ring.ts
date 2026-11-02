import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["cursor-ring", "toggle"], "Toggle Cursor Ring");
}
