import { Editor } from "../model/core/editor";
import { MenuMove } from "../model/lists/menu";
import { Seek } from "../model/assist/references";
import { Expander } from "../model/navigation/expand";
import { Folds } from "../model/navigation/folds";
import { noWorkspace } from "../model/workspace/workspace";
import { Command, CommandTable, Context } from "./context";
import { isEmpty } from "../model/core/selection";

export function heads(e: Editor): string {
	const parts: string[] = [];
	for (const s of e.selections.ranges) {
		parts.push(s.isEmpty() ? `${s.head}` : `${s.anchor}-${s.head}`);
	}
	return parts.join(",");
}

export type Adder = (table: CommandTable) => void;

export function runner(
	adds: Adder[],
	saved: string[] = [],
	refusal: string | null = null,
	scrolled: int32[] = [],
): (e: Editor, name: string) => void {
	const table: CommandTable = new Map<string, Command>();
	for (const add of adds) { add(table); }
	let clipboard = "";
	let wrap = 0;
	const cx: Context = {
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
		findBar: (replace: boolean): void => {},
		goToLine: (): void => {},
		findAgain: (backwards: boolean): void => {},
		hover: (): void => {},
		goTo: (seek: Seek): void => {},
		goToDiagnostic: (forward: boolean): void => {},
		showCompletions: (): void => {},
		completionMenu: (move: MenuMove): void => {},
		confirmCompletion: (replace: boolean | null): void => {},
		hideCompletions: (): void => {},
		showSignatureHelp: (): void => {},
		cycleSignature: (forward: boolean): void => {},
		hideSignatureHelp: (): void => {},
		format: (selections: boolean): void => {},
		rename: (): void => {},
		findReferences: (): void => {},
		moveList: (move: MenuMove): void => {},
		confirmList: (): void => {},
		hideList: (): void => {},
		codeActions: (): void => {},
		toggleInlayHints: (): void => {},
		outline: (): void => {},
		palette: (): void => {},
		workspace: noWorkspace(),
		navigate: (back: boolean): void => {},
		expander: new Expander(null),
		folds: new Folds(null),
		scrollRows: (rows: int32): void => { scrolled.push(rows); },
	};
	return (e: Editor, name: string): void => {
		const command = table.get(name);
		if (command === undefined) { throw new Error(`no command ${name}`); }
		command(e, cx);
	};
}
