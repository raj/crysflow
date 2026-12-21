// Font Awesome icon mapping for the component sidebar.
//
// Component definitions carry a Lucide-style icon name (`def.icon`, e.g.
// "BrainCircuit"); this table translates each known name to its Font Awesome
// solid class. Unknown names fall back to a per-category icon, then to a
// generic one. Category headers use `categoryIcon`.

const COMPONENT_ICONS: Record<string, string> = {
  // Inputs & Outputs
  MessagesSquare: "fa-comments",
  Type: "fa-i-cursor",
  Webhook: "fa-tower-broadcast",
  FolderOpen: "fa-folder-open",
  FileText: "fa-file-lines",
  FileSpreadsheet: "fa-file-excel",
  Globe: "fa-globe",
  // Models
  BrainCircuit: "fa-microchip",
  AudioLines: "fa-wave-square",
  // Prompts
  Braces: "fa-code",
  ListOrdered: "fa-list-ol",
  // Output Parsers
  LetterText: "fa-font",
  ClipboardList: "fa-clipboard-list",
  ArrowLeftRight: "fa-right-left",
  // Agents & utilities
  Bot: "fa-robot",
  Waypoints: "fa-diagram-project",
  Repeat: "fa-repeat",
  Split: "fa-code-branch",
  Combine: "fa-object-group",
  Timer: "fa-stopwatch",
  // Memory
  History: "fa-clock-rotate-left",
  // Tools
  Calculator: "fa-calculator",
  Search: "fa-magnifying-glass",
  Scissors: "fa-scissors",
  PlugZap: "fa-bolt",
  Database: "fa-database",
};

const CATEGORY_ICONS: Record<string, string> = {
  Agents: "fa-robot",
  Data: "fa-database",
  Embeddings: "fa-cubes",
  "Flow Utilities": "fa-gears",
  "Inputs & Outputs": "fa-inbox",
  Memory: "fa-brain",
  Models: "fa-microchip",
  "Output Parsers": "fa-filter",
  Prompts: "fa-comment-dots",
  Tools: "fa-screwdriver-wrench",
};

const FALLBACK_ICON = "fa-cube";

export const ICON_PREFIX = "fa-solid";

function categoryOf(categoryKey: string): string {
  // Sidebar keys are either "Category" or "Bundle · Category".
  const parts = categoryKey.split("·");
  return (parts[parts.length - 1] ?? categoryKey).trim();
}

export function componentIcon(iconName: string | undefined, categoryKey: string): string {
  const name = className(iconName ? COMPONENT_ICONS[iconName] : undefined);
  if (name) return name;
  return categoryIcon(categoryKey);
}

export function categoryIcon(categoryKey: string): string {
  return className(CATEGORY_ICONS[categoryOf(categoryKey)]) ?? `${ICON_PREFIX} ${FALLBACK_ICON}`;
}

function className(icon: string | undefined): string | null {
  return icon ? `${ICON_PREFIX} ${icon}` : null;
}
