import { LaunchProps } from "@raycast/api";
import { hud } from "./lib/perch";

export default async function Command(props: LaunchProps<{ arguments: { minutes?: string } }>) {
  const minutes = Number.parseInt(props.arguments.minutes ?? "", 10);
  await hud(Number.isFinite(minutes) && minutes > 0 ? ["break", "start", "--minutes", String(minutes)] : ["break", "start"], "Break started");
}
