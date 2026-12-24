import { Editor } from "../model/core/editor";
import { wordAround } from "../model/core/motion";
import { Sel, end, isEmpty, span, start } from "../model/core/selection";
import {
	WordCase,
	oppositeCase,
	reversedLines,
	sortedLines,
	toWordCase,
	toggledCase,
	uniqueLines,
} from "../model/editing/transform";
import { Command, CommandTable, Context } from "./context";
import { lineGroups, replaceTargets } from "./shared";

function convertCase(e: Editor, convert: (text: string) => string): void {
	const targets: Sel[] = [];
	const texts: string[] = [];
	let changed = false;
	for (const s of e.selections.ranges) {
		const [from, to] = wordAround(e.doc, s.head);
		const target = s.isEmpty() ? span(from, to) : s;
		const old = e.doc.slice(target.start(), target.end());
		const text = convert(old);
		changed = changed || text != old;
		targets.push(target);
		texts.push(text);
	}
	if (changed) { replaceTargets(e, targets, texts, e.selections.primary); }
}

function rewriteLineGroups(e: Editor, rewrite: (lines: string[]) => string[]): void {
	const doc = e.doc;
	const targets: Sel[] = [];
	const texts: string[] = [];
	let primary = 0;
	let i = 0;
	for (const g of lineGroups(e, true)) {
		const first = e.selections.ranges[i];
		if (e.selections.primary >= i) { primary = targets.length; }
		i += g.members;
		const from = doc.lineStart(g.first);
		const to = doc.lineEnd(g.last);
		targets.push(first.anchor <= first.head ? span(from, to) : span(to, from));
		texts.push(rewrite(doc.slice(from, to).split("\n")).join("\n"));
	}
	replaceTargets(e, targets, texts, primary);
}

export function addCaseAndSortCommands(table: CommandTable): void {
	const caseBy = (convert: (text: string) => string): Command =>
		(e: Editor, cx: Context): void => { convertCase(e, convert); };
	const wordCase = (style: WordCase): Command =>
		caseBy((text: string): string => toWordCase(text, style));
	table.set("convertToUpperCase", caseBy((text: string): string => text.toUpperCase()));
	table.set("convertToLowerCase", caseBy((text: string): string => text.toLowerCase()));
	table.set("convertToTitleCase", wordCase(WordCase.Title));
	table.set("convertToSnakeCase", wordCase(WordCase.Snake));
	table.set("convertToKebabCase", wordCase(WordCase.Kebab));
	table.set("convertToUpperCamelCase", wordCase(WordCase.UpperCamel));
	table.set("convertToLowerCamelCase", wordCase(WordCase.LowerCamel));
	table.set("convertToOppositeCase", caseBy(oppositeCase));
	table.set("toggleCase", caseBy(toggledCase));
	const linesBy = (rewrite: (lines: string[]) => string[]): Command =>
		(e: Editor, cx: Context): void => { rewriteLineGroups(e, rewrite); };
	const sorting = (ignoreCase: boolean): Command =>
		linesBy((lines: string[]): string[] => sortedLines(lines, ignoreCase));
	const unique = (ignoreCase: boolean): Command =>
		linesBy((lines: string[]): string[] => uniqueLines(lines, ignoreCase));
	table.set("sortLinesCaseSensitive", sorting(false));
	table.set("sortLinesCaseInsensitive", sorting(true));
	table.set("uniqueLinesCaseSensitive", unique(false));
	table.set("uniqueLinesCaseInsensitive", unique(true));
	table.set("reverseLines", linesBy(reversedLines));
}

when (testBuild) {
	import { span } from "../model/core/selection";
	import { editorAt } from "../model/testing";
	import { addCursorCommands } from "./cursors";
	import { addHistoryCommands } from "./history";
	import { heads, runner } from "./testing";

	test "a case command converts the word around a caret and selects it, or the selection itself" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("foo barBaz qux", [7]);
		run(e, "convertToSnakeCase");
		assert e.doc.text() == "foo bar_baz qux";
		assert heads(e) == "4-11";
		e.select({ ranges: [span(3, 0)], primary: 0 });
		run(e, "convertToUpperCase");
		assert e.doc.text() == "FOO bar_baz qux";
		assert heads(e) == "3-0";
		run(e, "undo");
		assert e.doc.text() == "foo bar_baz qux";
		const end = editorAt("abc def", [3]);
		run(end, "convertToUpperCase");
		assert end.doc.text() == "ABC def";
		assert heads(end) == "0-3";
	}

	test "a case command that changes nothing leaves the carets where they are" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("ABC  x", [1, 4]);
		run(e, "convertToUpperCase");
		assert heads(e) == "1,4";
		run(e, "convertToLowerCase");
		assert e.doc.text() == "abc  x";
		assert heads(e) == "0-3,4";
	}

	test "case commands run at every cursor as one step, and two carets in one word convert it once" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("one two", [1, 5]);
		run(e, "convertToTitleCase");
		assert e.doc.text() == "One Two";
		assert heads(e) == "0-3,4-7";
		run(e, "undo");
		assert e.doc.text() == "one two";
		const word = editorAt("hello", [1, 3]);
		run(word, "convertToUpperCase");
		assert word.doc.text() == "HELLO";
		assert heads(word) == "0-5";
	}

	test "camel, kebab, opposite and toggled case follow one another on a selection" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("foo_bar", [2]);
		run(e, "convertToLowerCamelCase");
		assert e.doc.text() == "fooBar";
		run(e, "convertToUpperCamelCase");
		assert e.doc.text() == "FooBar";
		run(e, "convertToKebabCase");
		assert e.doc.text() == "foo-bar";
		assert heads(e) == "0-7";
		run(e, "convertToOppositeCase");
		assert e.doc.text() == "FOO-BAR";
		run(e, "toggleCase");
		assert e.doc.text() == "foo-bar";
		run(e, "toggleCase");
		assert e.doc.text() == "FOO-BAR";
	}

	test "sorting takes the whole lines a selection touches and selects them" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("c\nb\na\nz", [0]);
		e.select({ ranges: [span(1, 5)], primary: 0 });
		run(e, "sortLinesCaseSensitive");
		assert e.doc.text() == "a\nb\nc\nz";
		assert heads(e) == "0-5";
		run(e, "undo");
		assert e.doc.text() == "c\nb\na\nz";
		const one = editorAt("b\na", [1]);
		run(one, "sortLinesCaseSensitive");
		assert one.doc.text() == "b\na";
		assert heads(one) == "0-1";
		const back = editorAt("b\na", [0]);
		back.select({ ranges: [span(3, 0)], primary: 0 });
		run(back, "sortLinesCaseSensitive");
		assert back.doc.text() == "a\nb";
		assert heads(back) == "3-0";
	}

	test "line commands work on each block of lines, and neighbouring cursors form one block" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("1\n2\n3\nx\n4\n5", [0]);
		e.select({ ranges: [span(0, 3), span(8, 11)], primary: 1 });
		run(e, "reverseLines");
		assert e.doc.text() == "2\n1\n3\nx\n5\n4";
		assert heads(e) == "0-3,8-11";
		assert e.selections.primary == 1;
		const near = editorAt("b\na\nc", [0, 2]);
		run(near, "sortLinesCaseSensitive");
		assert near.doc.text() == "a\nb\nc";
		assert heads(near) == "0-3";
	}

	test "unique lines drop later repeats, a selection ending at a line start leaves that line out" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("a\na\nb\nc\nc", [0]);
		e.select({ ranges: [span(0, 5), span(8, 8)], primary: 0 });
		run(e, "uniqueLinesCaseSensitive");
		assert e.doc.text() == "a\nb\nc\nc";
		assert heads(e) == "0-3,6-7";
		const edge = editorAt("a\na\na", [0]);
		edge.select({ ranges: [span(0, 4)], primary: 0 });
		run(edge, "uniqueLinesCaseSensitive");
		assert edge.doc.text() == "a\na";
		assert heads(edge) == "0-1";
	}

	test "the case-insensitive line commands fold ASCII case and keep the first of equal lines" {
		const run = runner([addCaseAndSortCommands, addCursorCommands, addHistoryCommands]);
		const e = editorAt("b\nB\na\nA", [0]);
		run(e, "selectAll");
		run(e, "sortLinesCaseInsensitive");
		assert e.doc.text() == "a\nA\nb\nB";
		run(e, "uniqueLinesCaseInsensitive");
		assert e.doc.text() == "a\nb";
		assert heads(e) == "0-3";
	}
}
