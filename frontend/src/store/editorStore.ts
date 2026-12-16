import { create } from "zustand";
import type { FlowDocument } from "../api/flowTypes";
import { emptyFlow } from "../api/flowTypes";

export type Page = "projects" | "editor" | "playground" | "monitor" | "settings";

interface EditorState {
  page: Page;
  setPage: (page: Page) => void;

  flowId: string | null;
  flow: FlowDocument | null;
  version: number;
  dirty: boolean;
  openFlow: (id: string, doc: FlowDocument, version: number) => void;
  setFlow: (doc: FlowDocument) => void;
  markSaved: (version: number) => void;
  newFlow: (name: string) => void;

  selectedNodeId: string | null;
  setSelectedNode: (id: string | null) => void;

  apiKey: string;
  setApiKey: (key: string) => void;
}

export const useEditorStore = create<EditorState>((set) => ({
  page: "projects",
  setPage: (page) => set({ page }),

  flowId: null,
  flow: null,
  version: 1,
  dirty: false,
  openFlow: (id, doc, version) =>
    set({ flowId: id, flow: doc, version, dirty: false, page: "editor", selectedNodeId: null }),
  setFlow: (doc) => set({ flow: doc, dirty: true }),
  markSaved: (version) => set({ version, dirty: false }),
  newFlow: (name) =>
    set({ flowId: null, flow: emptyFlow(name), version: 1, dirty: true, page: "editor" }),

  selectedNodeId: null,
  setSelectedNode: (id) => set({ selectedNodeId: id }),

  // Session-scoped only: a long-lived localStorage token is readable by
  // any XSS on this origin. The operator re-enters/pastes per session.
  apiKey: sessionStorage.getItem("crysflow.api_key") ?? "",
  setApiKey: (key) => {
    if (key) {
      sessionStorage.setItem("crysflow.api_key", key);
    } else {
      sessionStorage.removeItem("crysflow.api_key");
    }
    set({ apiKey: key });
  },
}));
