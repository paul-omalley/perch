import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { useState } from "react";
import { explain, perchList, perchText, withToast } from "./lib/perch";
import { Detail } from "@raycast/api";

interface PerchAction {
  id: string;
  category?: string;
  targetable?: boolean;
  title?: string;
}

function Describe({ id }: { id: string }) {
  const { data, isLoading, error } = usePromise(() => perchText(["action", "describe", id]), []);
  return <Detail isLoading={isLoading} navigationTitle={id} markdown={error ? `**${explain(error)}**` : "```\n" + (data ?? "") + "\n```"} />;
}

export default function Command() {
  const { data, isLoading, error } = usePromise(() => perchList<PerchAction>(["action", "list", "--runnable"]), []);
  const [category, setCategory] = useState("all");
  const categories = Array.from(new Set((data ?? []).map((a) => a.category ?? "other"))).sort();
  const shown = (data ?? []).filter((a) => category === "all" || (a.category ?? "other") === category);
  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Run an action"
      searchBarAccessory={
        <List.Dropdown tooltip="Category" onChange={setCategory} value={category}>
          <List.Dropdown.Item title="All categories" value="all" />
          {categories.map((c) => (
            <List.Dropdown.Item key={c} title={c} value={c} />
          ))}
        </List.Dropdown>
      }
    >
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {shown.map((a) => (
        <List.Item
          key={a.id}
          title={a.title ?? a.id}
          subtitle={a.id}
          keywords={[a.id, a.category ?? ""]}
          icon={Icon.Bolt}
          accessories={[{ tag: a.category ?? "other" }]}
          actions={
            <ActionPanel>
              <Action title="Run Action" icon={Icon.Play} onAction={() => withToast(`Running ${a.title ?? a.id}`, ["action", "run", a.id])} />
              <Action.Push title="Describe" icon={Icon.QuestionMark} target={<Describe id={a.id} />} shortcut={{ modifiers: ["cmd"], key: "d" }} />
              <Action.CopyToClipboard title="Copy Action Id" content={a.id} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
