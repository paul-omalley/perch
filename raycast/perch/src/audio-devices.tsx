import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { explain, hud, perchJson } from "./lib/perch";

interface Device {
  uid: string;
  name: string;
  output: boolean;
  input: boolean;
  defaultOutput?: boolean;
  defaultInput?: boolean;
}

export default function Command() {
  const { data, isLoading, error, revalidate } = usePromise(async () => {
    const reply = (await perchJson(["audio", "list"])) as { value?: { devices?: Device[] } };
    return reply?.value?.devices ?? [];
  }, []);
  const section = (title: string, scope: "output" | "input") => (
    <List.Section title={title}>
      {(data ?? [])
        .filter((d) => d[scope])
        .map((d) => (
          <List.Item
            key={`${scope}-${d.uid}`}
            title={d.name}
            icon={scope === "output" ? Icon.SpeakerOn : Icon.Microphone}
            accessories={(scope === "output" ? d.defaultOutput : d.defaultInput) ? [{ icon: Icon.Checkmark, tooltip: "Default" }] : []}
            actions={
              <ActionPanel>
                <Action
                  title="Make Default"
                  icon={Icon.Checkmark}
                  onAction={async () => {
                    await hud(["audio", scope, d.uid], d.name);
                    revalidate();
                  }}
                />
              </ActionPanel>
            }
          />
        ))}
    </List.Section>
  );
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Choose an audio device">
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {section("Output", "output")}
      {section("Microphone", "input")}
    </List>
  );
}
