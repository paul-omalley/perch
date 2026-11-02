import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["mirror", "toggle"], "Toggle Mirror");
}
