import {
  Action,
  ActionPanel,
  Alert,
  Color,
  confirmAlert,
  Form,
  Icon,
  List,
  open,
  showHUD,
  showToast,
  Toast,
  useNavigation,
} from "@raycast/api";
import { readFileSync, statSync } from "fs";
import { homedir } from "os";
import { join } from "path";
import { useEffect, useState } from "react";

const SNAPSHOT = join(homedir(), "Library/Application Support/Handzoff/tickets.json");

type Question = { header: string; question: string; options: string[]; multiple: boolean; custom: boolean };
type Ticket = {
  key: string;
  summary: string;
  status: string;
  view: "inbox" | "board" | "snoozed" | "archive";
  state: string;
  progress: number;
  url: string;
  question?: Question;
  actions: string[];
};
type Snapshot = { updatedAt: string; promptTemplates: string[]; tickets: Ticket[] };

const SECTIONS: { view: Ticket["view"]; title: string }[] = [
  { view: "inbox", title: "Inbox" },
  { view: "board", title: "Board" },
  { view: "snoozed", title: "Snoozed" },
  { view: "archive", title: "Archive" },
];

const STATE_COLORS: Record<string, Color> = {
  failed: Color.Red,
  "verification inconclusive": Color.Orange,
  "needs input": Color.Yellow,
  "needs review": Color.Purple,
  implementing: Color.Blue,
  analyzing: Color.Blue,
  testing: Color.Blue,
  analyzed: Color.Green,
  tested: Color.Green,
  "in review": Color.Green,
  "pull request needs you": Color.Purple,
  "pull request blocked": Color.Red,
  settled: Color.SecondaryText,
};

function loadSnapshot(): Snapshot | undefined {
  try {
    return JSON.parse(readFileSync(SNAPSHOT, "utf8")) as Snapshot;
  } catch {
    return undefined;
  }
}

function useSnapshot() {
  const [snapshot, setSnapshot] = useState<Snapshot | undefined>(loadSnapshot);
  useEffect(() => {
    let mtime = 0;
    const timer = setInterval(() => {
      try {
        const next = statSync(SNAPSHOT).mtimeMs;
        if (next !== mtime) {
          mtime = next;
          setSnapshot(loadSnapshot());
        }
      } catch {
        // Handzoff has not written a snapshot yet
      }
    }, 1000);
    return () => clearInterval(timer);
  }, []);
  return snapshot;
}

async function run(action: string, ticket: Ticket, params: Record<string, string> = {}, hud?: string) {
  const query = new URLSearchParams({ key: ticket.key, ...params }).toString();
  await open(`handzoff://${action}?${query}`);
  if (hud) await showHUD(hud);
}

export default function Command() {
  const snapshot = useSnapshot();
  const [view, setView] = useState("all");

  if (!snapshot) {
    return (
      <List>
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Handzoff is not running"
          description="Start Handzoff so it can publish its tickets."
          actions={
            <ActionPanel>
              <Action title="Open Handzoff" icon={Icon.AppWindow} onAction={() => open("handzoff://open")} />
            </ActionPanel>
          }
        />
      </List>
    );
  }

  const sections = SECTIONS.filter((s) => view === "all" || s.view === view);
  return (
    <List
      searchBarPlaceholder="Search tickets…"
      searchBarAccessory={
        <List.Dropdown tooltip="View" onChange={setView} storeValue>
          <List.Dropdown.Item title="All" value="all" />
          {SECTIONS.map((s) => (
            <List.Dropdown.Item key={s.view} title={s.title} value={s.view} />
          ))}
        </List.Dropdown>
      }
    >
      {sections.map((section) => (
        <List.Section key={section.view} title={section.title}>
          {snapshot.tickets
            .filter((t) => t.view === section.view)
            .map((ticket) => (
              <TicketItem key={ticket.key} ticket={ticket} templates={snapshot.promptTemplates} />
            ))}
        </List.Section>
      ))}
    </List>
  );
}

function TicketItem({ ticket, templates }: { ticket: Ticket; templates: string[] }) {
  const has = (action: string) => ticket.actions.includes(action);
  const accessories: List.Item.Accessory[] = [
    { tag: { value: ticket.state, color: STATE_COLORS[ticket.state] ?? Color.SecondaryText } },
  ];
  if (ticket.status) accessories.unshift({ text: ticket.status });

  return (
    <List.Item
      title={ticket.summary}
      subtitle={ticket.key}
      keywords={[ticket.key, ticket.status, ticket.state]}
      icon={{ source: Icon.CircleProgress100, tintColor: STATE_COLORS[ticket.state] ?? Color.SecondaryText }}
      accessories={accessories}
      actions={
        <ActionPanel title={ticket.key}>
          <ActionPanel.Section>
            {has("answer") && ticket.question && (
              <Action.Push
                title="Answer Question…"
                icon={Icon.QuestionMarkCircle}
                target={<AnswerForm ticket={ticket} question={ticket.question} />}
              />
            )}
            {has("retry") && (
              <Action title="Retry" icon={Icon.ArrowClockwise} onAction={() => run("retry", ticket, {}, "Retrying")} />
            )}
            {has("resume") && (
              <Action title="Resume" icon={Icon.Play} onAction={() => run("resume", ticket, {}, "Resumed")} />
            )}
            {has("pause") && (
              <Action title="Pause" icon={Icon.Pause} onAction={() => run("pause", ticket, {}, "Paused")} />
            )}
            {has("fix-checks") && (
              <Action
                title="Fix Failing Checks"
                icon={Icon.WrenchScrewdriver}
                onAction={() => run("fix-checks", ticket, {}, `Fixing checks for ${ticket.key}`)}
              />
            )}
            {has("address-review") && (
              <Action
                title="Address Review Comments"
                icon={Icon.SpeechBubbleActive}
                onAction={() => run("address-review", ticket, {}, `Addressing review for ${ticket.key}`)}
              />
            )}
            {has("open-pr") && (
              <Action title="Open Pull Request" icon={Icon.Globe} onAction={() => run("open-pr", ticket)} />
            )}
            <Action.OpenInBrowser title="Open in Jira" url={ticket.url} />
            <Action
              title="Analyze"
              icon={Icon.MagnifyingGlass}
              shortcut={{ modifiers: ["cmd"], key: "a" }}
              onAction={() => run("analyze", ticket, {}, `Analyzing ${ticket.key}`)}
            />
            {has("implement") && (
              <Action
                title="Implement"
                icon={Icon.Hammer}
                shortcut={{ modifiers: ["cmd"], key: "i" }}
                onAction={() => run("implement", ticket, {}, `Implementing ${ticket.key}`)}
              />
            )}
            {has("test") && (
              <Action
                title="Run Tests"
                icon={Icon.Bug}
                shortcut={{ modifiers: ["cmd"], key: "t" }}
                onAction={() => run("test", ticket, {}, `Testing ${ticket.key}`)}
              />
            )}
            <Action.Push
              title="Prompt…"
              icon={Icon.Message}
              shortcut={{ modifiers: ["cmd"], key: "p" }}
              target={<PromptForm ticket={ticket} templates={templates} />}
            />
          </ActionPanel.Section>
          <ActionPanel.Section title="Open">
            {has("open-analysis") && (
              <Action title="Open Analysis" icon={Icon.Document} onAction={() => run("open-analysis", ticket)} />
            )}
            {has("copy-analysis") && (
              <Action
                title="Copy Analysis for Jira"
                icon={Icon.Clipboard}
                onAction={() => run("copy-analysis", ticket, {}, "Copied analysis")}
              />
            )}
            {has("open-summary") && (
              <Action title="Open Summary" icon={Icon.Document} onAction={() => run("open-summary", ticket)} />
            )}
            {has("open-test-report") && (
              <Action title="Open Test Report" icon={Icon.Document} onAction={() => run("open-test-report", ticket)} />
            )}
            {has("open-log") && <Action title="Open Log" icon={Icon.Terminal} onAction={() => run("open-log", ticket)} />}
            {has("open-worktree") && (
              <Action
                title="Open Worktree"
                icon={Icon.Folder}
                shortcut={{ modifiers: ["cmd"], key: "o" }}
                onAction={() => run("open-worktree", ticket)}
              />
            )}
            <Action title="Open in OpenCode" icon={Icon.Terminal} onAction={() => run("open-opencode", ticket)} />
            {has("open-t3") && <Action title="Open in T3 Code" icon={Icon.Code} onAction={() => run("open-t3", ticket)} />}
            {has("continue-session") && (
              <Action
                title="Continue Session"
                icon={Icon.ArrowClockwise}
                onAction={() => run("continue-session", ticket)}
              />
            )}
            {has("view-transcript") && (
              <Action title="View Transcript" icon={Icon.Text} onAction={() => run("view-transcript", ticket)} />
            )}
            <Action
              title="Re-Fetch Ticket Context"
              icon={Icon.Download}
              onAction={() => run("refetch", ticket, {}, "Re-fetching context")}
            />
            <Action.CopyToClipboard title="Copy Key" content={ticket.key} shortcut={{ modifiers: ["cmd"], key: "." }} />
          </ActionPanel.Section>
          <ActionPanel.Section title="Organize">
            {has("settle") && (
              <Action
                title="Settle"
                icon={Icon.CheckCircle}
                shortcut={{ modifiers: ["cmd"], key: "s" }}
                onAction={() => run("settle", ticket, {}, `Settled ${ticket.key}`)}
              />
            )}
            {has("unsettle") && (
              <Action title="Unsettle" icon={Icon.Circle} onAction={() => run("unsettle", ticket, {}, "Unsettled")} />
            )}
            {has("snooze") && (
              <ActionPanel.Submenu title="Snooze…" icon={Icon.Clock}>
                <Action title="1 Hour" onAction={() => run("snooze", ticket, { hours: "1" }, "Snoozed for 1 hour")} />
                <Action
                  title="Until Tomorrow"
                  onAction={() => run("snooze", ticket, { hours: "24" }, "Snoozed until tomorrow")}
                />
                <Action title="One Week" onAction={() => run("snooze", ticket, { hours: "168" }, "Snoozed for a week")} />
              </ActionPanel.Submenu>
            )}
            {has("unsnooze") && (
              <Action title="Unsnooze" icon={Icon.Bell} onAction={() => run("unsnooze", ticket, {}, "Unsnoozed")} />
            )}
          </ActionPanel.Section>
          <ActionPanel.Section>
            {has("delete-worktrees") && (
              <Action
                title="Delete Worktrees"
                icon={Icon.Trash}
                style={Action.Style.Destructive}
                onAction={() =>
                  confirmDestructive(ticket, "delete-worktrees", "Removes the ticket's worktrees. Branches are kept.")
                }
              />
            )}
            <Action
              title="Delete Row"
              icon={Icon.XMarkCircle}
              style={Action.Style.Destructive}
              onAction={() =>
                confirmDestructive(ticket, "delete-row", "Removes worktrees and hides the ticket permanently.")
              }
            />
          </ActionPanel.Section>
        </ActionPanel>
      }
    />
  );
}

async function confirmDestructive(ticket: Ticket, action: string, message: string) {
  const confirmed = await confirmAlert({
    title: `${action === "delete-row" ? "Delete row" : "Delete worktrees for"} ${ticket.key}?`,
    message,
    primaryAction: { title: "Delete", style: Alert.ActionStyle.Destructive },
  });
  if (confirmed) await run(action, ticket, {}, "Deleted");
}

function PromptForm({ ticket, templates }: { ticket: Ticket; templates: string[] }) {
  const { pop } = useNavigation();
  const [prompt, setPrompt] = useState("");
  return (
    <Form
      navigationTitle={ticket.key}
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="Start Session"
            icon={Icon.Message}
            onSubmit={async () => {
              if (!prompt.trim()) {
                await showToast({ style: Toast.Style.Failure, title: "Prompt is empty" });
                return;
              }
              await run("prompt", ticket, { text: prompt }, `Prompt sent to ${ticket.key}`);
              pop();
            }}
          />
        </ActionPanel>
      }
    >
      {templates.length > 0 && (
        <Form.Dropdown id="template" title="Template" defaultValue="" onChange={(t) => t && setPrompt(t)}>
          <Form.Dropdown.Item title="None" value="" />
          {templates.map((t) => (
            <Form.Dropdown.Item key={t} title={t} value={t} />
          ))}
        </Form.Dropdown>
      )}
      <Form.TextArea id="prompt" title="Prompt" placeholder="What should the agent do?" value={prompt} onChange={setPrompt} />
    </Form>
  );
}

function AnswerForm({ ticket, question }: { ticket: Ticket; question: Question }) {
  const { pop } = useNavigation();
  return (
    <Form
      navigationTitle={ticket.key}
      actions={
        <ActionPanel>
          <Action.SubmitForm
            title="Send Answer"
            onSubmit={async (values: { choice?: string | string[]; custom?: string }) => {
              const picked = Array.isArray(values.choice) ? values.choice : values.choice ? [values.choice] : [];
              const answer = values.custom?.trim() || picked.join(", ");
              if (!answer) {
                await showToast({ style: Toast.Style.Failure, title: "Pick or write an answer" });
                return;
              }
              await run("answer", ticket, { text: answer }, "Answer sent");
              pop();
            }}
          />
        </ActionPanel>
      }
    >
      <Form.Description title={question.header} text={question.question} />
      {question.options.length > 0 &&
        (question.multiple ? (
          <Form.TagPicker id="choice" title="Options">
            {question.options.map((o) => (
              <Form.TagPicker.Item key={o} title={o} value={o} />
            ))}
          </Form.TagPicker>
        ) : (
          <Form.Dropdown id="choice" title="Option">
            {question.options.map((o) => (
              <Form.Dropdown.Item key={o} title={o} value={o} />
            ))}
          </Form.Dropdown>
        ))}
      {question.custom && <Form.TextArea id="custom" title="Custom Answer" placeholder="Optional free-form answer" />}
    </Form>
  );
}
