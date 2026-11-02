import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { explain, perchList, withToast } from "./lib/perch";

interface Macro {
  id: string;
  name: string;
  mode?: string;
  stepCount?: number;
  bindingCount?: number;
}

export default function Command() {
  const { data, isLoading, error, revalidate } = usePromise(() => perchList<Macro>(["macro", "list"]), []);
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Play a macro">
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {(data ?? []).map((m) => (
        <List.Item
          key={m.id}
          title={m.name}
          icon={Icon.Keyboard}
          accessories={[{ text: `${m.stepCount ?? 0} steps` }, ...(m.mode ? [{ tag: m.mode }] : [])]}
          actions={
            <ActionPanel>
              <Action title="Run Macro" icon={Icon.Play} onAction={() => withToast(`Playing ${m.name}`, ["macro", "run", m.id])} />
              <Action title="Stop All Macros" icon={Icon.Stop} onAction={() => withToast("Stopping macros", ["macro", "stop-all"])} shortcut={{ modifiers: ["cmd"], key: "." }} />
              <Action.CopyToClipboard title="Copy Macro Id" content={m.id} />
              <Action title="Reload" icon={Icon.ArrowClockwise} onAction={revalidate} shortcut={{ modifiers: ["cmd"], key: "r" }} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
