import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["scene", "off"], "Exit Scene");
}
