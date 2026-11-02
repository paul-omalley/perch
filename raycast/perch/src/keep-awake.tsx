import { Action, ActionPanel, Form, Icon, List, popToRoot } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { explain, perchText, withToast } from "./lib/perch";

const CHOICES: [string, string[]][] = [
  ["15 minutes", ["--minutes", "15"]],
  ["30 minutes", ["--minutes", "30"]],
  ["1 hour", ["--minutes", "60"]],
  ["2 hours", ["--minutes", "120"]],
  ["4 hours", ["--minutes", "240"]],
  ["Until turned off", []],
];

function Until() {
  return (
    <Form
      navigationTitle="Keep Awake until a time"
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="Keep Awake"
            onSubmit={async (v: { time: string }) => {
              if (!v.time.trim()) return;
              if (await withToast("Keep Awake", ["keep-awake", "on", "--until", v.time.trim()])) await popToRoot();
            }}
          />
        </ActionPanel>
      }
    >
      <Form.TextField id="time" title="Until" placeholder="5pm or 17:30" />
    </Form>
  );
}

function WhileOpen() {
  return (
    <Form
      navigationTitle="Keep Awake while an app is open"
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="Keep Awake"
            onSubmit={async (v: { app: string }) => {
              if (!v.app.trim()) return;
              if (await withToast("Keep Awake", ["keep-awake", "on", "--app", v.app.trim()])) await popToRoot();
            }}
          />
        </ActionPanel>
      }
    >
      <Form.TextField id="app" title="App" placeholder="Keynote" />
    </Form>
  );
}

export default function Command() {
  const status = usePromise(() => perchText(["keep-awake", "status"]), []);
  return (
    <List isLoading={status.isLoading} searchBarPlaceholder="Keep Awake">
      <List.Section title="Now">
        <List.Item
          title={status.error ? explain(status.error) : status.data?.split("\n")[0] || "Keep Awake"}
          icon={Icon.Info}
          actions={
            <ActionPanel>
              <Action title="Turn Off" icon={Icon.Stop} onAction={async () => { await withToast("Keep Awake is off", ["keep-awake", "off"]); status.revalidate(); }} />
              <Action title="Reload" icon={Icon.ArrowClockwise} onAction={status.revalidate} />
            </ActionPanel>
          }
        />
      </List.Section>
      <List.Section title="Turn on">
        {CHOICES.map(([title, args]) => (
          <List.Item
            key={title}
            title={title}
            icon={Icon.Clock}
            actions={
              <ActionPanel>
                <Action title="Keep Awake" icon={Icon.Play} onAction={async () => { await withToast(`Keep Awake: ${title}`, ["keep-awake", "on", ...args]); status.revalidate(); }} />
              </ActionPanel>
            }
          />
        ))}
        <List.Item title="Until a time" icon={Icon.Calendar} actions={<ActionPanel><Action.Push title="Choose a Time" target={<Until />} /></ActionPanel>} />
        <List.Item title="While an app is open" icon={Icon.AppWindow} actions={<ActionPanel><Action.Push title="Choose an App" target={<WhileOpen />} /></ActionPanel>} />
      </List.Section>
    </List>
  );
}
