import { Editor } from "../model/core/editor";
import { acceptLater } from "../model/core/lateEdits";
import { savedEdits } from "../model/editing/saveEdits";
import { Seek } from "../model/assist/references";
import { MenuMove } from "../model/lists/menu";
import { CommandTable, Context } from "./context";

export function addDelegatedCommands(table: CommandTable): void {
	table.set("save", (e: Editor, cx: Context): void => {
		const _skipped = acceptLater(e, savedEdits(e.doc, e.trimOnSave, e.finalNewlineOnSave), e.doc.version(), "");
		if (cx.save(e.doc.fileText()) === null) { e.markSaved(); }
	});
	table.set("find", (e: Editor, cx: Context): void => { cx.findBar(false); });
	table.set("goToLine", (e: Editor, cx: Context): void => { cx.goToLine(); });
	table.set("replace", (e: Editor, cx: Context): void => { cx.findBar(true); });
	table.set("findNext", (e: Editor, cx: Context): void => {
		if (!cx.workspace.stepSearch(true)) { cx.findAgain(false); }
	});
	table.set("findPrev", (e: Editor, cx: Context): void => {
		if (!cx.workspace.stepSearch(false)) { cx.findAgain(true); }
	});
	table.set("hover", (e: Editor, cx: Context): void => { cx.hover(); });
	table.set("goToDefinition", (e: Editor, cx: Context): void => { cx.goTo(Seek.Definitions); });
	table.set("goToTypeDefinition", (e: Editor, cx: Context): void => { cx.goTo(Seek.TypeDefinitions); });
	table.set("goToImplementation", (e: Editor, cx: Context): void => { cx.goTo(Seek.Implementations); });
	table.set("goToDeclaration", (e: Editor, cx: Context): void => { cx.goTo(Seek.Declarations); });
	table.set("nextDiagnostic", (e: Editor, cx: Context): void => { cx.goToDiagnostic(true); });
	table.set("prevDiagnostic", (e: Editor, cx: Context): void => { cx.goToDiagnostic(false); });
	table.set("showCompletions", (e: Editor, cx: Context): void => { cx.showCompletions(); });
	table.set("completionPrevious", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.Previous); });
	table.set("completionNext", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.Next); });
	table.set("completionFirst", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.First); });
	table.set("completionLast", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.Last); });
	table.set("confirmCompletion", (e: Editor, cx: Context): void => { cx.confirmCompletion(null); });
	table.set("confirmCompletionReplace", (e: Editor, cx: Context): void => { cx.confirmCompletion(true); });
	table.set("hideCompletions", (e: Editor, cx: Context): void => { cx.hideCompletions(); });
	table.set("showSignatureHelp", (e: Editor, cx: Context): void => { cx.showSignatureHelp(); });
	table.set("signaturePrevious", (e: Editor, cx: Context): void => { cx.cycleSignature(false); });
	table.set("signatureNext", (e: Editor, cx: Context): void => { cx.cycleSignature(true); });
	table.set("hideSignatureHelp", (e: Editor, cx: Context): void => { cx.hideSignatureHelp(); });
	table.set("format", (e: Editor, cx: Context): void => { cx.format(false); });
	table.set("formatSelections", (e: Editor, cx: Context): void => { cx.format(true); });
	table.set("rename", (e: Editor, cx: Context): void => { cx.rename(); });
	table.set("findReferences", (e: Editor, cx: Context): void => { cx.findReferences(); });
	table.set("listPrevious", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.Previous); });
	table.set("listNext", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.Next); });
	table.set("listFirst", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.First); });
	table.set("listLast", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.Last); });
	table.set("confirmList", (e: Editor, cx: Context): void => { cx.confirmList(); });
	table.set("hideList", (e: Editor, cx: Context): void => { cx.hideList(); });
	table.set("codeActions", (e: Editor, cx: Context): void => { cx.codeActions(); });
	table.set("toggleInlayHints", (e: Editor, cx: Context): void => { cx.toggleInlayHints(); });
	table.set("outline", (e: Editor, cx: Context): void => { cx.outline(); });
	table.set("palette", (e: Editor, cx: Context): void => { cx.palette(); });
	table.set("quickOpen", (e: Editor, cx: Context): void => { cx.workspace.quickOpen(); });
	table.set("projectSearch", (e: Editor, cx: Context): void => { cx.workspace.projectSearch(); });
	table.set("projectSymbols", (e: Editor, cx: Context): void => { cx.workspace.projectSymbols(); });
	table.set("projectDiagnostics", (e: Editor, cx: Context): void => { cx.workspace.projectDiagnostics(); });
	table.set("closeTab", (e: Editor, cx: Context): void => { cx.workspace.closeTab(); });
	table.set("reopenClosedTab", (e: Editor, cx: Context): void => { cx.workspace.reopenClosed(); });
	table.set("reloadFile", (e: Editor, cx: Context): void => { cx.workspace.reloadFile(); });
	table.set("nextTab", (e: Editor, cx: Context): void => { cx.workspace.stepTab(true); });
	table.set("previousTab", (e: Editor, cx: Context): void => { cx.workspace.stepTab(false); });
	table.set("activateTab1", (e: Editor, cx: Context): void => { cx.workspace.activateTab(0); });
	table.set("activateTab2", (e: Editor, cx: Context): void => { cx.workspace.activateTab(1); });
	table.set("activateTab3", (e: Editor, cx: Context): void => { cx.workspace.activateTab(2); });
	table.set("activateTab4", (e: Editor, cx: Context): void => { cx.workspace.activateTab(3); });
	table.set("activateTab5", (e: Editor, cx: Context): void => { cx.workspace.activateTab(4); });
	table.set("activateTab6", (e: Editor, cx: Context): void => { cx.workspace.activateTab(5); });
	table.set("activateTab7", (e: Editor, cx: Context): void => { cx.workspace.activateTab(6); });
	table.set("activateTab8", (e: Editor, cx: Context): void => { cx.workspace.activateTab(7); });
	table.set("activateTab9", (e: Editor, cx: Context): void => { cx.workspace.activateTab(8); });
	table.set("lastTab", (e: Editor, cx: Context): void => { cx.workspace.activateTab(-1); });
	table.set("switchTabs", (e: Editor, cx: Context): void => { cx.workspace.switchTabs(false); });
	table.set("switchTabsBack", (e: Editor, cx: Context): void => { cx.workspace.switchTabs(true); });
	table.set("goBack", (e: Editor, cx: Context): void => { cx.navigate(true); });
	table.set("goForward", (e: Editor, cx: Context): void => { cx.navigate(false); });
	table.set("expandSelection", (e: Editor, cx: Context): void => { cx.expander.grow(e); });
	table.set("shrinkSelection", (e: Editor, cx: Context): void => { cx.expander.shrink(e); });
}

when (testBuild) {
	import { editorAt } from "../model/testing";
	import { addHistoryCommands } from "./history";
	import { addTypingCommands } from "./typing";
	import { heads, runner } from "./testing";

	test "save hands over the file text with the line ending the file had" {
		const saved: string[] = [];
		const run = runner([addDelegatedCommands, addTypingCommands, addHistoryCommands], saved);
		const e = editorAt("a\r\nb", [1]);
		run(e, "newline");
		run(e, "save");
		assert saved.length == 1;
		assert saved[0] == "a\r\n\r\nb\r\n";
	}

	test "a save trims trailing whitespace and ends the file with one newline, undone in one step" {
		const saved: string[] = [];
		const run = runner([addDelegatedCommands, addTypingCommands, addHistoryCommands], saved);
		const e = editorAt("a  \nb\t\n\n\n", [1]);
		run(e, "save");
		assert saved[0] == "a\nb\n";
		assert e.doc.text() == "a\nb\n";
		assert heads(e) == "1";
		assert !e.isDirty();
		run(e, "undo");
		assert e.doc.text() == "a  \nb\t\n\n\n";
	}

	test "a save with the save-time edits turned off writes the text as it is" {
		const saved: string[] = [];
		const e = editorAt("a  \nb", [1]);
		e.trimOnSave = false;
		e.finalNewlineOnSave = false;
		runner([addDelegatedCommands, addTypingCommands, addHistoryCommands], saved)(e, "save");
		assert saved[0] == "a  \nb";
	}

	test "a save leaves the editor clean only when the file was written" {
		const e = editorAt("a", [1]);
		runner([addDelegatedCommands, addTypingCommands, addHistoryCommands], [], "disk full")(e, "newline");
		runner([addDelegatedCommands, addTypingCommands, addHistoryCommands], [], "disk full")(e, "save");
		assert e.isDirty();
		runner([addDelegatedCommands, addTypingCommands, addHistoryCommands])(e, "save");
		assert !e.isDirty();
	}

	function reached(names: string[], searching: boolean = false): string {
		const calls: string[] = [];
		const run = runner([addDelegatedCommands], [], null, [], calls, searching);
		const e = editorAt("x", [0]);
		for (const name of names) { run(e, name); }
		return calls.join(", ");
	}

	test "tab commands reach the workspace with tabs counted from zero and the last tab as -1" {
		assert reached(["activateTab1", "activateTab5", "activateTab9", "lastTab"]) == "activateTab 0, activateTab 4, activateTab 8, activateTab -1";
		assert reached(["nextTab", "previousTab", "switchTabs", "switchTabsBack"]) == "stepTab yes, stepTab no, switchTabs no, switchTabs yes";
		assert reached(["closeTab", "reopenClosedTab", "reloadFile", "quickOpen", "projectSearch", "projectSymbols", "projectDiagnostics"])
			== "closeTab, reopenClosed, reloadFile, quickOpen, projectSearch, projectSymbols, projectDiagnostics";
	}

	test "each go-to command asks for its own kind of location" {
		assert reached(["goToDefinition", "goToTypeDefinition", "goToImplementation", "goToDeclaration"])
			== "goTo definitions, goTo type definitions, goTo implementations, goTo declarations";
		assert reached(["nextDiagnostic", "prevDiagnostic", "goBack", "goForward"]) == "goToDiagnostic yes, goToDiagnostic no, navigate yes, navigate no";
	}

	test "find next and previous step the project search while it is open, else the find bar" {
		assert reached(["findNext", "findPrev"]) == "stepSearch yes, findAgain no, stepSearch no, findAgain yes";
		assert reached(["findNext", "findPrev"], true) == "stepSearch yes, stepSearch no";
		assert reached(["find", "replace", "goToLine"]) == "findBar no, findBar yes, goToLine";
	}

	test "menu and list commands hand their move, confirmation and dismissal to the context" {
		assert reached(["completionPrevious", "completionNext", "completionFirst", "completionLast"])
			== "completionMenu previous, completionMenu next, completionMenu first, completionMenu last";
		assert reached(["listPrevious", "listNext", "listFirst", "listLast", "confirmList", "hideList"])
			== "moveList previous, moveList next, moveList first, moveList last, confirmList, hideList";
		assert reached(["showCompletions", "confirmCompletion", "confirmCompletionReplace", "hideCompletions"])
			== "showCompletions, confirmCompletion, confirmCompletion yes, hideCompletions";
		assert reached(["showSignatureHelp", "signaturePrevious", "signatureNext", "hideSignatureHelp"])
			== "showSignatureHelp, cycleSignature no, cycleSignature yes, hideSignatureHelp";
	}

	test "language commands reach the context once each" {
		assert reached(["hover", "format", "formatSelections", "rename", "findReferences", "codeActions", "toggleInlayHints", "outline", "palette"])
			== "hover, format no, format yes, rename, findReferences, codeActions, toggleInlayHints, outline, palette";
	}
}
