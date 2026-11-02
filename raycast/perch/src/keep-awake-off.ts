import { hud } from "./lib/perch";

export default async function Command() {
  await hud(["keep-awake", "off"], "Keep Awake is off");
}
