import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["break", "stop"], "Break timer ended");
}
