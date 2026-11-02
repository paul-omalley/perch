import { Action, ActionPanel, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { useState } from "react";
import { explain, perchList, withToast } from "./lib/perch";

interface Setting {
  key: string;
  type?: string;
  tier?: string;
  value?: unknown;
}

function shown(v: unknown): string {
  if (v === null || v === undefined) return "";
  if (typeof v === "object") return JSON.stringify(v);
  return String(v);
}

export default function Command() {
  const [text, setText] = useState("");
  const { data, isLoading, error, revalidate } = usePromise((q: string) => perchList<Setting>(q.trim() ? ["setting", "list", "--search", q.trim()] : ["setting", "list"]), [text]);
  return (
    <List isLoading={isLoading} searchBarPlaceholder="Search settings (for example ring, awake, scroll)" onSearchTextChange={setText} throttle>
      {error && <List.EmptyView icon={Icon.ExclamationMark} title="Perch" description={explain(error)} />}
      {(data ?? []).map((s) => (
        <List.Item
          key={s.key}
          title={s.key}
          icon={s.type === "bool" || typeof s.value === "boolean" ? (s.value ? Icon.CheckCircle : Icon.Circle) : Icon.Gear}
          accessories={[{ text: shown(s.value) }, ...(s.tier && s.tier !== "safe" ? [{ tag: s.tier }] : [])]}
          actions={
            <ActionPanel>
              {typeof s.value === "boolean" && (
                <Action
                  title={s.value ? "Turn Off" : "Turn On"}
                  icon={Icon.Switch}
                  onAction={async () => { await withToast(`${s.key}`, ["setting", "set", s.key, String(!s.value)]); revalidate(); }}
                />
              )}
              <Action.CopyToClipboard title="Copy Key" content={s.key} />
              <Action.CopyToClipboard title="Copy Value" content={shown(s.value)} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
