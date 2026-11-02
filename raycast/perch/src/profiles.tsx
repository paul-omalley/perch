import { Action, ActionPanel, Detail, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { explain, perchList, perchText } from "./lib/perch";

interface Profile {
  id: string;
  deviceName?: string;
  app?: string;
  appName?: string;
  bindingCount?: number;
}

function Show({ id }: { id: string }) {
  const { data, isLoading, error } = usePromise(() => perchText(["profile", "show", id]), []);
  return <Detail isLoading={isLoading} navigationTitle="Profile" markdown={error ? `**${explain(error)}**` : "```\n" + (data ?? "") + "\n```"} />;
}

export default function Command() {
  const { data, isLoading, error } = usePromise(() => perchList<Profile>(["profile", "list"]), []);
  const active = usePromise(() => perchText(["profile", "active"]), []);
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Per-app profiles">
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      <List.Section title="In use now">
        <List.Item title={active.error ? explain(active.error) : active.data?.split("\n").join("   ") || "Nothing yet"} icon={Icon.Info} />
      </List.Section>
      <List.Section title="Profiles">
        {(data ?? []).map((p) => (
          <List.Item
            key={p.id}
            title={p.appName ?? p.app ?? "All apps"}
            subtitle={p.deviceName}
            icon={Icon.Person}
            accessories={[{ text: `${p.bindingCount ?? 0} bindings` }]}
            actions={
              <ActionPanel>
                <Action.Push title="Show Profile" icon={Icon.List} target={<Show id={p.id} />} />
                <Action.CopyToClipboard title="Copy Profile Id" content={p.id} />
              </ActionPanel>
            }
          />
        ))}
      </List.Section>
    </List>
  );
}
