import { Action, ActionPanel, Detail, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { explain, perchList, perchText } from "./lib/perch";
import { pick } from "./lib/cli";

interface Device {
  id: string;
  name: string;
  family?: string;
  state?: string;
  transport?: string;
  bindingCount?: number;
}

function Bindings({ id, name }: { id: string; name: string }) {
  const { data, isLoading, error } = usePromise(() => perchText(["binding", "list", "--device", id, "--effective"]), []);
  return <Detail isLoading={isLoading} navigationTitle={`${name}: what each control does`} markdown={error ? `**${explain(error)}**` : "```\n" + (data ?? "") + "\n```"} />;
}

function Health({ id, name }: { id: string; name: string }) {
  const { data, isLoading, error } = usePromise(() => perchText(["health", "show", id]), []);
  return <Detail isLoading={isLoading} navigationTitle={`${name}: health`} markdown={error ? `**${explain(error)}**` : "```\n" + (data ?? "") + "\n```"} />;
}

export default function Command() {
  const { data, isLoading, error, revalidate } = usePromise(() => perchList<Device>(["device", "list"]), []);
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Your devices">
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {(data ?? []).map((d) => {
        const battery = pick(d, "battery.percent");
        return (
          <List.Item
            key={d.id}
            title={d.name}
            subtitle={d.family}
            icon={d.family === "keyboard" ? Icon.Keyboard : Icon.Mouse}
            accessories={[
              ...(typeof battery === "number" ? [{ icon: Icon.Battery, text: `${battery}%` }] : []),
              ...(d.state ? [{ tag: d.state }] : []),
              ...(d.transport ? [{ text: d.transport }] : []),
            ]}
            actions={
              <ActionPanel>
                <Action.Push title="Show What Each Control Does" icon={Icon.List} target={<Bindings id={d.id} name={d.name} />} />
                <Action.Push title="Show Health" icon={Icon.Heartbeat} target={<Health id={d.id} name={d.name} />} shortcut={{ modifiers: ["cmd"], key: "h" }} />
                <Action.CopyToClipboard title="Copy Device Id" content={d.id} />
                <Action title="Reload" icon={Icon.ArrowClockwise} onAction={revalidate} shortcut={{ modifiers: ["cmd"], key: "r" }} />
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
