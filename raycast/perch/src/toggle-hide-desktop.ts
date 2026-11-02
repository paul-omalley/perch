import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["hide-desktop", "toggle"], "Toggle Hide Desktop");
}
