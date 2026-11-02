import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["spotlight", "toggle"], "Toggle Find My Pointer");
}
