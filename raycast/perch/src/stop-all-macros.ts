import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["macro", "stop-all"], "Macros stopped");
}
