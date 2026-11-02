import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { withToast } from "./lib/perch";

const GROUPS: [string, [string, string][]][] = [
  ["Halves", [["Left Half", "left-half"], ["Right Half", "right-half"], ["Top Half", "top-half"], ["Bottom Half", "bottom-half"], ["Centre Half", "centre-half"]]],
  ["Quarters", [["Top Left", "top-left"], ["Top Right", "top-right"], ["Bottom Left", "bottom-left"], ["Bottom Right", "bottom-right"]]],
  ["Thirds", [["First Third", "first-third"], ["Centre Third", "centre-third"], ["Last Third", "last-third"], ["First Two Thirds", "first-two-thirds"], ["Centre Two Thirds", "centre-two-thirds"], ["Last Two Thirds", "last-two-thirds"]]],
  ["Size and place", [["Maximise", "maximise"], ["Almost Maximise", "almost-maximise"], ["Maximise Height", "maximise-height"], ["Centre", "centre"], ["Make Smaller", "make-smaller"], ["Make Larger", "make-larger"], ["Restore", "restore-window"]]],
  ["Move", [["Move Left", "move-left"], ["Move Right", "move-right"], ["Move Up", "move-up"], ["Move Down", "move-down"], ["Next Display", "next-display"], ["Previous Display", "previous-display"]]],
];

export default function Command() {
  return (
    <List searchBarPlaceholder="Snap the front window">
      {GROUPS.map(([group, items]) => (
        <List.Section key={group} title={group}>
          {items.map(([title, layout]) => (
            <List.Item
              key={layout}
              title={title}
              icon={Icon.AppWindowGrid2x2}
              actions={
                <ActionPanel>
                  <Action title={`Snap: ${title}`} icon={Icon.Check} onAction={() => withToast(title, ["window", "tile", layout])} />
                </ActionPanel>
              }
            />
          ))}
        </List.Section>
      ))}
    </List>
  );
}
