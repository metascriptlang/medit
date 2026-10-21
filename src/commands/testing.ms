import { Editor } from "../model/core/editor";
import { MenuMove } from "../model/lists/menu";
import { Seek, nounOf } from "../model/assist/references";
import { Expander } from "../model/navigation/expand";
import { Folds } from "../model/navigation/folds";
import { Workspace } from "../model/workspace/workspace";
import { Command, CommandTable, Context } from "./context";
import { isEmpty } from "../model/core/selection";

export function heads(e: Editor): string {
	const parts: string[] = [];
	for (const s of e.selections.ranges) {
		parts.push(s.isEmpty() ? `${s.head}` : `${s.anchor}-${s.head}`);
	}
	return parts.join(",");
}

function word(flag: boolean): string { return flag ? "yes" : "no"; }

function moveName(move: MenuMove): string {
	return match (move) {
		MenuMove.Previous => "previous",
		MenuMove.Next => "next",
		MenuMove.First => "first",
		MenuMove.Last => "last",
	};
}

function recordingWorkspace(calls: string[], searching: boolean): Workspace {
	return {
		quickOpen: (): void => { calls.push("quickOpen"); },
		projectSearch: (): void => { calls.push("projectSearch"); },
		projectSymbols: (): void => { calls.push("projectSymbols"); },
		stepSearch: (forward: boolean): boolean => {
			calls.push(`stepSearch ${word(forward)}`);
			return searching;
		},
		projectDiagnostics: (): void => { calls.push("projectDiagnostics"); },
		openAt: (uri: string, line: int32, character: int32): string | null => `${uri} is not open`,
		closeTab: (): void => { calls.push("closeTab"); },
		activateTab: (index: int32): void => { calls.push(`activateTab ${index}`); },
		stepTab: (forward: boolean): void => { calls.push(`stepTab ${word(forward)}`); },
		switchTabs: (last: boolean): void => { calls.push(`switchTabs ${word(last)}`); },
		keyUp: (ctrl: boolean): void => {},
		reopenClosed: (): void => { calls.push("reopenClosed"); },
		reloadFile: (): void => { calls.push("reloadFile"); },
		navigate: (back: boolean): void => {},
		changed: (): void => {},
		measured: (cellWidth: float64, rowHeight: float64): void => {},
	};
}

export type Adder = (table: CommandTable) => void;

export function recordingContext(
	saved: string[] = [],
	refusal: string | null = null,
	scrolled: int32[] = [],
	calls: string[] = [],
	searching: boolean = false,
): Context {
	let clipboard = "";
	let wrap = 0;
	return {
		pageRows: (): int32 => 2,
		wrapWidth: (): int32 => wrap,
		toggleWrap: (): void => { wrap = wrap == 0 ? 8 : 0; },
		clip: {
			write: (text: string): void => { clipboard = text; },
			read: (done: (text: string) => void): void => { done(clipboard); },
		},
		save: (text: string): string | null => {
			saved.push(text);
			return refusal;
		},
		findBar: (replace: boolean): void => { calls.push(`findBar ${word(replace)}`); },
		goToLine: (): void => { calls.push("goToLine"); },
		findAgain: (backwards: boolean): void => { calls.push(`findAgain ${word(backwards)}`); },
		hover: (): void => { calls.push("hover"); },
		goTo: (seek: Seek): void => { calls.push(`goTo ${nounOf(seek)}`); },
		goToDiagnostic: (forward: boolean): void => { calls.push(`goToDiagnostic ${word(forward)}`); },
		showCompletions: (): void => { calls.push("showCompletions"); },
		completionMenu: (move: MenuMove): void => { calls.push(`completionMenu ${moveName(move)}`); },
		confirmCompletion: (replace: boolean | null): void => {
			calls.push(replace === null ? "confirmCompletion" : `confirmCompletion ${word(replace as boolean)}`);
		},
		hideCompletions: (): void => { calls.push("hideCompletions"); },
		showSignatureHelp: (): void => { calls.push("showSignatureHelp"); },
		cycleSignature: (forward: boolean): void => { calls.push(`cycleSignature ${word(forward)}`); },
		hideSignatureHelp: (): void => { calls.push("hideSignatureHelp"); },
		format: (selections: boolean): void => { calls.push(`format ${word(selections)}`); },
		rename: (): void => { calls.push("rename"); },
		findReferences: (): void => { calls.push("findReferences"); },
		moveList: (move: MenuMove): void => { calls.push(`moveList ${moveName(move)}`); },
		confirmList: (): void => { calls.push("confirmList"); },
		hideList: (): void => { calls.push("hideList"); },
		codeActions: (): void => { calls.push("codeActions"); },
		toggleInlayHints: (): void => { calls.push("toggleInlayHints"); },
		outline: (): void => { calls.push("outline"); },
		palette: (): void => { calls.push("palette"); },
		workspace: recordingWorkspace(calls, searching),
		navigate: (back: boolean): void => { calls.push(`navigate ${word(back)}`); },
		expander: new Expander(null),
		folds: new Folds(null),
		scrollRows: (rows: int32): void => { scrolled.push(rows); },
	};
}

export function runner(
	adds: Adder[],
	saved: string[] = [],
	refusal: string | null = null,
	scrolled: int32[] = [],
	calls: string[] = [],
	searching: boolean = false,
): (e: Editor, name: string) => void {
	const table: CommandTable = new Map<string, Command>();
	for (const add of adds) { add(table); }
	const cx = recordingContext(saved, refusal, scrolled, calls, searching);
	return (e: Editor, name: string): void => {
		const command = table.get(name);
		if (command === undefined) { throw new Error(`no command ${name}`); }
		command(e, cx);
	};
}
