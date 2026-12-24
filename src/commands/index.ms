import { Command, CommandTable } from "./context";
import { addCaseAndSortCommands } from "./caseAndSort";
import { addClipboardCommands } from "./clipboard";
import { addCommentCommands } from "./comments";
import { addCursorCommands } from "./cursors";
import { addDelegatedCommands } from "./delegated";
import { addFoldingCommands } from "./folding";
import { addHistoryCommands } from "./history";
import { addLineCommands } from "./lines";
import { addMotionCommands } from "./motions";
import { addTypingCommands } from "./typing";

export { Clip, Command, Context } from "./context";
export { insertText } from "./typing";
export { paste } from "./clipboard";
export { Gesture, drag, press } from "./gestures";

export function commands(): CommandTable {
	const table: CommandTable = new Map<string, Command>();
	addMotionCommands(table);
	addCursorCommands(table);
	addTypingCommands(table);
	addLineCommands(table);
	addCommentCommands(table);
	addCaseAndSortCommands(table);
	addClipboardCommands(table);
	addHistoryCommands(table);
	addFoldingCommands(table);
	addDelegatedCommands(table);
	return table;
}

when (testBuild) {
	import { KeyPlatform, completionKeymap, defaultKeymap, signatureKeymap } from "../input/keymap";
	import { editorAt } from "../model/testing";
	import { Expander } from "../model/navigation/expand";
	import { Ancestor, SyntaxNode } from "../model/navigation/syntaxTree";
	import { heads, recordingContext } from "./testing";

	test "every binding names a command" {
		const table = commands();
		const missing: string[] = [];
		const apple = defaultKeymap([], KeyPlatform.Apple).commands();
		for (const name of [...defaultKeymap().commands(), ...apple, ...completionKeymap().commands(), ...signatureKeymap(true).commands()]) {
			if (!table.has(name)) { missing.push(name); }
		}
		assert missing.length == 0;
	}

	struct Case {
		name: string;
		text: string;
		at: int32[];
		before: string[];
		want: string;
	}

	function c(name: string, text: string, at: int32[], want: string, before: string[] = []): Case {
		return { name, text, at, before, want };
	}

	const CALL_TEXT = "ab cd";
	const BLOCKS = "a {\n  b {\n    c\n  }\n}\n";
	const NESTED = "a {\n b {\n  c {\n   d {\n    e {\n     f {\n      g {\n       h {\n        i {\n"
		+ "         j\n        }\n       }\n      }\n     }\n    }\n   }\n  }\n }\n}\n";

	function wordInside(text: string): Ancestor {
		const nodes: SyntaxNode[] = [
			{ from: 0, to: 2, named: true, kind: "identifier" },
			{ from: 0, to: text.byteLength as int32, named: true, kind: "program" },
		];
		return (from: int32, to: int32): SyntaxNode | null => {
			for (const n of nodes) {
				if (n.from <= from && to <= n.to && n.to - n.from > to - from) { return n; }
			}
			return null;
		};
	}

	function lineBreaksShown(text: string): string { return text.split("\n").join("/"); }

	function effectOf(table: CommandTable, k: Case): [string, string] {
		const calls: string[] = [];
		const scrolled: int32[] = [];
		const saved: string[] = [];
		const cx = recordingContext(saved, null, scrolled, calls);
		cx.expander = new Expander(wordInside(k.text));
		const e = editorAt(k.text, k.at);
		e.lineComment = "// ";
		e.blockComment = { open: "/* ", close: " */" };
		let mark = 0;
		const state = (): string => {
			let out = `${e.doc.text() == k.text ? "=" : lineBreaksShown(e.doc.text())} @${heads(e)}`;
			if ((calls.length as int32) > mark) {
				out += ` | ${calls.slice(mark, calls.length as int32).join(", ")}`;
			}
			for (const rows of scrolled) { out += ` | scroll ${rows}`; }
			for (const text of saved) { out += ` | saved ${lineBreaksShown(text)}`; }
			cx.clip.read((text: string): void => {
				if (text.byteLength > 0) { out += ` | clip ${lineBreaksShown(text)}`; }
			});
			if (cx.wrapWidth() != 0) { out += ` | wrap ${cx.wrapWidth()}`; }
			for (const f of cx.folds.shown(e.doc)) { out += ` | fold ${f.from}-${f.to}`; }
			return out;
		};
		for (const name of k.before) { (table.get(name) as Command)(e, cx); }
		mark = calls.length as int32;
		const start = state();
		(table.get(k.name) as Command)(e, cx);
		return [start, state()];
	}

	const CASES: Case[] = [
		c("left", "abc", [1], "= @0"),
		c("selectLeft", "abc", [1], "= @1-0"),
		c("right", "abc", [1], "= @2"),
		c("selectRight", "abc", [1], "= @1-2"),
		c("up", "ab\ncd\nef", [4], "= @1"),
		c("selectUp", "ab\ncd\nef", [4], "= @4-1"),
		c("down", "ab\ncd\nef", [4], "= @7"),
		c("selectDown", "ab\ncd\nef", [4], "= @4-7"),
		c("pageUp", "a\nb\nc\nd\ne", [4], "= @0"),
		c("selectPageUp", "a\nb\nc\nd\ne", [4], "= @4-0"),
		c("pageDown", "a\nb\nc\nd\ne", [4], "= @8"),
		c("selectPageDown", "a\nb\nc\nd\ne", [4], "= @4-8"),
		c("wordLeft", "ab cd ef", [4], "= @3"),
		c("selectWordLeft", "ab cd ef", [4], "= @4-3"),
		c("wordRight", "ab cd ef", [4], "= @5"),
		c("selectWordRight", "ab cd ef", [4], "= @4-5"),
		c("home", "  ab cd", [5], "= @2"),
		c("selectHome", "  ab cd", [5], "= @5-2"),
		c("end", "  ab cd", [5], "= @7"),
		c("selectEnd", "  ab cd", [5], "= @5-7"),
		c("docStart", "ab\ncd", [4], "= @0"),
		c("selectDocStart", "ab\ncd", [4], "= @4-0"),
		c("docEnd", "ab\ncd", [1], "= @5"),
		c("selectDocEnd", "ab\ncd", [1], "= @1-5"),
		c("subwordLeft", "fooBarBaz", [5], "= @3"),
		c("selectSubwordLeft", "fooBarBaz", [5], "= @5-3"),
		c("subwordRight", "fooBarBaz", [4], "= @6"),
		c("selectSubwordRight", "fooBarBaz", [4], "= @4-6"),
		c("scrollLineUp", "a", [0], "= @0 | scroll -1"),
		c("scrollLineDown", "a", [0], "= @0 | scroll 1"),
		c("scrollPageUp", "a", [0], "= @0 | scroll -2"),
		c("scrollPageDown", "a", [0], "= @0 | scroll 2"),
		c("toggleWrap", "a", [0], "= @0 | wrap 8"),
		c("selectAll", "ab\ncd", [1], "= @0-5"),
		c("selectLine", "ab\ncd", [1], "= @0-3"),
		c("selectNextOccurrence", "ab x ab x ab", [1], "= @0-2"),
		c("selectNextOccurrence", "ab x ab x ab", [1], "= @0-2,5-7", ["selectNextOccurrence"]),
		c("selectPreviousOccurrence", "ab x ab x ab", [6], "= @0-2,5-7", ["selectNextOccurrence"]),
		c("skipToNextOccurrence", "ab x ab x ab", [1], "= @5-7", ["selectNextOccurrence"]),
		c("selectAllOccurrences", "ab x ab x ab", [1], "= @0-2,5-7,10-12"),
		c("moveToEnclosingBracket", "f(ab)", [3], "= @4"),
		c("addCursorAbove", "ab\ncd\nef", [4], "= @1,4"),
		c("addCursorBelow", "ab\ncd\nef", [4], "= @4,7"),
		c("collapse", "abc", [1], "= @2", ["selectRight"]),
		c("newline", "  ab", [3], "  a/  b @6"),
		c("tab", "ab", [1], "a\tb @2"),
		c("indent", "ab", [1], "\tab @2"),
		c("outdent", "\tab", [2], "ab @1"),
		c("backspace", "abc", [2], "ac @1"),
		c("delete", "abc", [1], "ac @1"),
		c("deleteWordLeft", "ab cd ef", [5], "ab  ef @3"),
		c("deleteWordRight", "ab cd ef", [3], "ab  ef @3"),
		c("deleteToRowStart", "ab\n  cd ef", [8], "ab/ef @3"),
		c("deleteToRowEnd", "ab cd\nef", [2], "ab/ef @2"),
		c("deleteSubwordLeft", "fooBarBaz", [6], "fooBaz @3"),
		c("deleteSubwordRight", "fooBarBaz", [3], "fooBaz @3"),
		c("newlineBelow", "  a\nb", [2], "  a/  /b @6"),
		c("newlineAbove", "  a\nb", [2], "  /  a/b @2"),
		c("moveLineUp", "a\nb\nc", [2], "b/a/c @0"),
		c("moveLineDown", "a\nb\nc", [2], "a/c/b @4"),
		c("duplicateLineUp", "a\nb\nc", [2], "a/b/b/c @2"),
		c("duplicateLineDown", "a\nb\nc", [2], "a/b/b/c @4"),
		c("deleteLine", "a\nb\nc", [2], "a/c @2"),
		c("joinLines", "a\n  b\nc", [0], "a b/c @1"),
		c("toggleComments", "a", [0], "// a @3"),
		c("toggleBlockComments", "ab", [0], "/* a */b @0-7", ["selectRight"]),
		c("convertToUpperCase", "fooBar x", [1], "FOOBAR x @0-6"),
		c("convertToLowerCase", "fooBar x", [1], "foobar x @0-6"),
		c("convertToTitleCase", "fooBar x", [1], "Foo Bar x @0-7"),
		c("convertToSnakeCase", "fooBar x", [1], "foo_bar x @0-7"),
		c("convertToKebabCase", "fooBar x", [1], "foo-bar x @0-7"),
		c("convertToUpperCamelCase", "fooBar x", [1], "FooBar x @0-6"),
		c("convertToLowerCamelCase", "foo_bar x", [1], "fooBar x @0-6"),
		c("convertToOppositeCase", "fooBar x", [1], "FOObAR x @0-6"),
		c("toggleCase", "fooBar x", [1], "foobar x @0-6"),
		c("sortLinesCaseSensitive", "b\na\nB", [0], "B/a/b @0-5", ["selectAll"]),
		c("sortLinesCaseInsensitive", "b\na\nB", [0], "a/b/B @0-5", ["selectAll"]),
		c("uniqueLinesCaseSensitive", "a\nA\na", [0], "a/A @0-3", ["selectAll"]),
		c("uniqueLinesCaseInsensitive", "a\nA\na", [0], "a @0-1", ["selectAll"]),
		c("reverseLines", "a\nb\nc", [0], "c/b/a @0-5", ["selectAll"]),
		c("copy", "abc", [0], "= @0-1 | clip a", ["selectRight"]),
		c("cut", "abc", [0], "bc @0 | clip a", ["selectRight"]),
		c("paste", "abc", [0], "abca @4 | clip a", ["selectRight", "copy", "docEnd"]),
		c("undo", "ab", [1], "= @1", ["newline"]),
		c("redo", "ab", [1], "a/b @2", ["newline", "undo"]),
		c("undoSelection", "ab", [0], "= @0", ["right"]),
		c("redoSelection", "ab", [0], "= @1", ["right", "undoSelection"]),
		c("fold", BLOCKS, [10], "= @9 | fold 9-18"),
		c("foldRecursive", BLOCKS, [10], "= @3 | fold 3-20"),
		c("foldAll", BLOCKS, [0], "= @0 | fold 3-20"),
		c("unfoldLines", BLOCKS, [10], "= @3 | fold 9-18", ["foldRecursive"]),
		c("unfoldRecursive", BLOCKS, [10], "= @3", ["foldRecursive"]),
		c("unfoldAll", BLOCKS, [0], "= @0", ["foldAll"]),
		c("toggleFold", BLOCKS, [0], "= @0 | fold 3-20"),
		c("foldAtLevel1", NESTED, [0], "= @0 | fold 3-135"),
		c("foldAtLevel2", NESTED, [0], "= @0 | fold 8-133"),
		c("foldAtLevel3", NESTED, [0], "= @0 | fold 14-130"),
		c("foldAtLevel4", NESTED, [0], "= @0 | fold 21-126"),
		c("foldAtLevel5", NESTED, [0], "= @0 | fold 29-121"),
		c("foldAtLevel6", NESTED, [0], "= @0 | fold 38-115"),
		c("foldAtLevel7", NESTED, [0], "= @0 | fold 48-108"),
		c("foldAtLevel8", NESTED, [0], "= @0 | fold 59-100"),
		c("foldAtLevel9", NESTED, [0], "= @0 | fold 71-91"),
		c("save", "a  ", [0], "a/ @0 | saved a/"),
		c("find", CALL_TEXT, [0], "= @0 | findBar no"),
		c("replace", CALL_TEXT, [0], "= @0 | findBar yes"),
		c("goToLine", CALL_TEXT, [0], "= @0 | goToLine"),
		c("findNext", CALL_TEXT, [0], "= @0 | stepSearch yes, findAgain no"),
		c("findPrev", CALL_TEXT, [0], "= @0 | stepSearch no, findAgain yes"),
		c("hover", CALL_TEXT, [0], "= @0 | hover"),
		c("goToDefinition", CALL_TEXT, [0], "= @0 | goTo definitions"),
		c("goToTypeDefinition", CALL_TEXT, [0], "= @0 | goTo type definitions"),
		c("goToImplementation", CALL_TEXT, [0], "= @0 | goTo implementations"),
		c("goToDeclaration", CALL_TEXT, [0], "= @0 | goTo declarations"),
		c("nextDiagnostic", CALL_TEXT, [0], "= @0 | goToDiagnostic yes"),
		c("prevDiagnostic", CALL_TEXT, [0], "= @0 | goToDiagnostic no"),
		c("showCompletions", CALL_TEXT, [0], "= @0 | showCompletions"),
		c("completionPrevious", CALL_TEXT, [0], "= @0 | completionMenu previous"),
		c("completionNext", CALL_TEXT, [0], "= @0 | completionMenu next"),
		c("completionFirst", CALL_TEXT, [0], "= @0 | completionMenu first"),
		c("completionLast", CALL_TEXT, [0], "= @0 | completionMenu last"),
		c("confirmCompletion", CALL_TEXT, [0], "= @0 | confirmCompletion"),
		c("confirmCompletionReplace", CALL_TEXT, [0], "= @0 | confirmCompletion yes"),
		c("hideCompletions", CALL_TEXT, [0], "= @0 | hideCompletions"),
		c("showSignatureHelp", CALL_TEXT, [0], "= @0 | showSignatureHelp"),
		c("signaturePrevious", CALL_TEXT, [0], "= @0 | cycleSignature no"),
		c("signatureNext", CALL_TEXT, [0], "= @0 | cycleSignature yes"),
		c("hideSignatureHelp", CALL_TEXT, [0], "= @0 | hideSignatureHelp"),
		c("format", CALL_TEXT, [0], "= @0 | format no"),
		c("formatSelections", CALL_TEXT, [0], "= @0 | format yes"),
		c("rename", CALL_TEXT, [0], "= @0 | rename"),
		c("findReferences", CALL_TEXT, [0], "= @0 | findReferences"),
		c("listPrevious", CALL_TEXT, [0], "= @0 | moveList previous"),
		c("listNext", CALL_TEXT, [0], "= @0 | moveList next"),
		c("listFirst", CALL_TEXT, [0], "= @0 | moveList first"),
		c("listLast", CALL_TEXT, [0], "= @0 | moveList last"),
		c("confirmList", CALL_TEXT, [0], "= @0 | confirmList"),
		c("hideList", CALL_TEXT, [0], "= @0 | hideList"),
		c("codeActions", CALL_TEXT, [0], "= @0 | codeActions"),
		c("toggleInlayHints", CALL_TEXT, [0], "= @0 | toggleInlayHints"),
		c("outline", CALL_TEXT, [0], "= @0 | outline"),
		c("palette", CALL_TEXT, [0], "= @0 | palette"),
		c("quickOpen", CALL_TEXT, [0], "= @0 | quickOpen"),
		c("projectSearch", CALL_TEXT, [0], "= @0 | projectSearch"),
		c("projectSymbols", CALL_TEXT, [0], "= @0 | projectSymbols"),
		c("projectDiagnostics", CALL_TEXT, [0], "= @0 | projectDiagnostics"),
		c("closeTab", CALL_TEXT, [0], "= @0 | closeTab"),
		c("reopenClosedTab", CALL_TEXT, [0], "= @0 | reopenClosed"),
		c("reloadFile", CALL_TEXT, [0], "= @0 | reloadFile"),
		c("nextTab", CALL_TEXT, [0], "= @0 | stepTab yes"),
		c("previousTab", CALL_TEXT, [0], "= @0 | stepTab no"),
		c("activateTab1", CALL_TEXT, [0], "= @0 | activateTab 0"),
		c("activateTab2", CALL_TEXT, [0], "= @0 | activateTab 1"),
		c("activateTab3", CALL_TEXT, [0], "= @0 | activateTab 2"),
		c("activateTab4", CALL_TEXT, [0], "= @0 | activateTab 3"),
		c("activateTab5", CALL_TEXT, [0], "= @0 | activateTab 4"),
		c("activateTab6", CALL_TEXT, [0], "= @0 | activateTab 5"),
		c("activateTab7", CALL_TEXT, [0], "= @0 | activateTab 6"),
		c("activateTab8", CALL_TEXT, [0], "= @0 | activateTab 7"),
		c("activateTab9", CALL_TEXT, [0], "= @0 | activateTab 8"),
		c("lastTab", CALL_TEXT, [0], "= @0 | activateTab -1"),
		c("switchTabs", CALL_TEXT, [0], "= @0 | switchTabs no"),
		c("switchTabsBack", CALL_TEXT, [0], "= @0 | switchTabs yes"),
		c("goBack", CALL_TEXT, [0], "= @0 | navigate yes"),
		c("goForward", CALL_TEXT, [0], "= @0 | navigate no"),
		c("expandSelection", CALL_TEXT, [1], "= @2-0"),
		c("shrinkSelection", CALL_TEXT, [1], "= @1", ["expandSelection"]),
	];

	test "every command in the table has a case, and none names a command the table lacks" {
		const table = commands();
		const named = new Set<string>();
		for (const k of CASES) {
			assert table.has(k.name);
			named.add(k.name);
		}
		const untested: string[] = [];
		for (const name of table.keys()) {
			if (!named.has(name)) { untested.push(name); }
		}
		assert untested.length == 0;
	}

	test "each command changes what its name says and nothing else" {
		const table = commands();
		const wrong: string[] = [];
		for (const k of CASES) {
			const [start, after] = effectOf(table, k);
			if (after == start || after != k.want) { wrong.push(`${k.name}: ${start} => ${after}`); }
		}
		for (const line of wrong) { console.log(line); }
		assert wrong.length == 0;
	}
}
