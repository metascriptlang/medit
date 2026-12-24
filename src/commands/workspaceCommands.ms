import { Workspace } from "../model/workspace/workspace";

export type WorkspaceCommand = (w: Workspace) => void;

export function workspaceCommands(): Map<string, WorkspaceCommand> {
	const table = new Map<string, WorkspaceCommand>();
	table.set("quickOpen", (w: Workspace): void => { w.quickOpen(); });
	table.set("projectSearch", (w: Workspace): void => { w.projectSearch(); });
	table.set("projectSymbols", (w: Workspace): void => { w.projectSymbols(); });
	table.set("projectDiagnostics", (w: Workspace): void => { w.projectDiagnostics(); });
	table.set("closeTab", (w: Workspace): void => { w.closeTab(); });
	table.set("reopenClosedTab", (w: Workspace): void => { w.reopenClosed(); });
	table.set("reloadFile", (w: Workspace): void => { w.reloadFile(); });
	table.set("nextTab", (w: Workspace): void => { w.stepTab(true); });
	table.set("previousTab", (w: Workspace): void => { w.stepTab(false); });
	table.set("activateTab1", (w: Workspace): void => { w.activateTab(0); });
	table.set("activateTab2", (w: Workspace): void => { w.activateTab(1); });
	table.set("activateTab3", (w: Workspace): void => { w.activateTab(2); });
	table.set("activateTab4", (w: Workspace): void => { w.activateTab(3); });
	table.set("activateTab5", (w: Workspace): void => { w.activateTab(4); });
	table.set("activateTab6", (w: Workspace): void => { w.activateTab(5); });
	table.set("activateTab7", (w: Workspace): void => { w.activateTab(6); });
	table.set("activateTab8", (w: Workspace): void => { w.activateTab(7); });
	table.set("activateTab9", (w: Workspace): void => { w.activateTab(8); });
	table.set("lastTab", (w: Workspace): void => { w.activateTab(-1); });
	table.set("switchTabs", (w: Workspace): void => { w.switchTabs(false); });
	table.set("switchTabsBack", (w: Workspace): void => { w.switchTabs(true); });
	return table;
}

