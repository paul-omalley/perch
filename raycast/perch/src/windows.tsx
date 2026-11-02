import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { explain, perchList, withToast } from "./lib/perch";
import { pick } from "./lib/cli";

interface Win {
  id: string;
  title?: string;
  minimised?: boolean;
  app?: { name?: string };
}

const TILES: [string, string][] = [
  ["Left Half", "left-half"],
  ["Right Half", "right-half"],
  ["Top Half", "top-half"],
  ["Bottom Half", "bottom-half"],
  ["Top Left", "top-left"],
  ["Top Right", "top-right"],
  ["Bottom Left", "bottom-left"],
  ["Bottom Right", "bottom-right"],
  ["First Third", "first-third"],
  ["Centre Third", "centre-third"],
  ["Last Third", "last-third"],
  ["First Two Thirds", "first-two-thirds"],
  ["Last Two Thirds", "last-two-thirds"],
  ["Maximise", "maximise"],
  ["Almost Maximise", "almost-maximise"],
  ["Centre", "centre"],
];

export default function Command() {
  const { data, isLoading, error, revalidate } = usePromise(() => perchList<Win>(["window", "list"]), []);
  const pinned = usePromise(() => perchList<Win>(["window", "pinned"]), []);
  const pinnedIds = new Set((pinned.data ?? []).map((w) => w.id));
  const act = async (title: string, args: string[]) => {
    await withToast(title, args);
    revalidate();
    pinned.revalidate();
  };
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Find a window">
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {(data ?? []).map((w) => {
        const app = String(pick(w, "app.name") ?? "Window");
        return (
          <List.Item
            key={w.id}
            title={w.title || app}
            subtitle={w.title ? app : undefined}
            icon={Icon.AppWindow}
            accessories={[...(pinnedIds.has(w.id) ? [{ icon: Icon.Pin, tooltip: "Pinned on top" }] : []), ...(w.minimised ? [{ tag: "minimised" }] : [])]}
            actions={
              <ActionPanel>
                <Action title="Focus" icon={Icon.Eye} onAction={() => act(`Focusing ${app}`, ["window", "focus", "--window", w.id])} />
                {pinnedIds.has(w.id) ? (
                  <Action title="Unpin" icon={Icon.PinDisabled} onAction={() => act("Unpinned", ["window", "unpin", "--window", w.id])} shortcut={{ modifiers: ["cmd"], key: "p" }} />
                ) : (
                  <Action title="Pin on Top" icon={Icon.Pin} onAction={() => act("Pinned", ["window", "pin", "--window", w.id])} shortcut={{ modifiers: ["cmd"], key: "p" }} />
                )}
                <ActionPanel.Submenu title="Tile" icon={Icon.AppWindowGrid2x2} shortcut={{ modifiers: ["cmd"], key: "t" }}>
                  {TILES.map(([title, layout]) => (
                    <Action key={layout} title={title} onAction={() => act(title, ["window", "tile", layout, "--window", w.id])} />
                  ))}
                </ActionPanel.Submenu>
                <Action title="Move to Next Display" icon={Icon.ArrowRight} onAction={() => act("Moved", ["window", "next-display", "--window", w.id])} shortcut={{ modifiers: ["cmd"], key: "]" }} />
                <Action title="Move to Previous Display" icon={Icon.ArrowLeft} onAction={() => act("Moved", ["window", "tile", "previous-display", "--window", w.id])} shortcut={{ modifiers: ["cmd"], key: "[" }} />
                <Action.CopyToClipboard title="Copy Window Id" content={w.id} />
              </ActionPanel>
            }
          />
        );
      })}
    </List>
  );
}
