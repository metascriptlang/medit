import { Editor } from "../model/core/editor";
import { MenuMove } from "../model/lists/menu";
import { Seek } from "../model/assist/references";
import { Expander } from "../model/navigation/expand";
import { Folds } from "../model/navigation/folds";
import { Workspace } from "../model/workspace/workspace";

export interface Clip {
	write: (text: string) => void;
	read: (done: (text: string) => void) => void;
}

export interface Context {
	pageRows: () => int32;
	wrapWidth: () => int32;
	toggleWrap: () => void;
	clip: Clip;
	save: (text: string) => string | null;
	findBar: (replace: boolean) => void;
	goToLine: () => void;
	findAgain: (backwards: boolean) => void;
	hover: () => void;
	goTo: (seek: Seek) => void;
	goToDiagnostic: (forward: boolean) => void;
	showCompletions: () => void;
	completionMenu: (move: MenuMove) => void;
	confirmCompletion: (replace: boolean | null) => void;
	hideCompletions: () => void;
	showSignatureHelp: () => void;
	cycleSignature: (forward: boolean) => void;
	hideSignatureHelp: () => void;
	format: (selections: boolean) => void;
	rename: () => void;
	findReferences: () => void;
	moveList: (move: MenuMove) => void;
	confirmList: () => void;
	hideList: () => void;
	codeActions: () => void;
	toggleInlayHints: () => void;
	outline: () => void;
	palette: () => void;
	workspace: Workspace;
	navigate: (back: boolean) => void;
	expander: Expander;
	folds: Folds;
	scrollRows: (rows: int32) => void;
}

export type Command = (e: Editor, cx: Context) => void;

export type CommandTable = Map<string, Command>;
