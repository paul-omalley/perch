import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["mouse-jump", "show"], "Mouse Jump");
}
