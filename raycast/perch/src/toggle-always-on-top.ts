import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["always-on-top", "toggle"], "Pin Front Window On Top");
}
