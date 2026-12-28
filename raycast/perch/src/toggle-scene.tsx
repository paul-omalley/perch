import { LaunchProps } from "@raycast/api";
import { hud } from "./lib/perch";

export default async function Command(props: LaunchProps<{ arguments: { name: string } }>) {
  await hud(["scene", "toggle", "--name", props.arguments.name], "Scene");
}
