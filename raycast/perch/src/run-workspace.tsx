import { Action, ActionPanel, Detail, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { Toast, showToast } from "@raycast/api";
import { explain, perchList, perchRaw, perchText } from "./lib/perch";
import { errorFrom } from "./lib/cli";

interface Workspace {
  id: string;
  name: string;
  itemCount?: number;
  displayCount?: number;
  runnableHere?: boolean;
}

function Plan({ id, name }: { id: string; name: string }) {
  const { data, isLoading, error } = usePromise(() => perchText(["workspace", "plan", id]), []);
  return <Detail isLoading={isLoading} navigationTitle={`${name}: plan`} markdown={error ? `**${explain(error)}**` : "```\n" + (data ?? "") + "\n```"} />;
}

async function run(w: Workspace) {
  // A workspace runs as a job; wait for it so the toast says how it went. Exit 1 means some apps failed (partial).
  const result = await perchRaw(["workspace", "run", w.id, "--wait"], 120_000);
  return result;
}

export default function Command() {
  const { data, isLoading, error, revalidate } = usePromise(() => perchList<Workspace>(["workspace", "list"]), []);
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Run a workspace">
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {(data ?? []).map((w) => (
        <List.Item
          key={w.id}
          title={w.name}
          icon={Icon.AppWindowGrid3x3}
          accessories={[
            { text: `${w.itemCount ?? 0} apps` },
            ...(w.runnableHere === false ? [{ icon: Icon.ExclamationMark, tooltip: "Some apps cannot run on this computer" }] : []),
          ]}
          actions={
            <ActionPanel>
              <Action
                title="Run Workspace"
                icon={Icon.Play}
                onAction={async () => {
                  const toast = await showToast({ style: Toast.Style.Animated, title: `Running ${w.name}` });
                  try {
                    const r = await run(w);
                    if (r.code === 0) { toast.style = Toast.Style.Success; toast.title = `${w.name} is ready`; }
                    else if (r.code === 1) { toast.style = Toast.Style.Failure; toast.title = `${w.name}: some apps failed`; toast.message = r.stdout.trim().split("\n").slice(-1)[0]; }
                    else throw errorFrom(r);
                  } catch (e) {
                    toast.style = Toast.Style.Failure; toast.title = "Perch"; toast.message = explain(e);
                  }
                }}
              />
              <Action.Push title="Show Plan (Dry Run)" icon={Icon.List} target={<Plan id={w.id} name={w.name} />} shortcut={{ modifiers: ["cmd"], key: "p" }} />
              <Action.CopyToClipboard title="Copy Workspace Id" content={w.id} />
              <Action title="Reload" icon={Icon.ArrowClockwise} onAction={revalidate} shortcut={{ modifiers: ["cmd"], key: "r" }} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
