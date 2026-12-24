import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { TextInputHandle } from "../../../../../../neon/src/components/primitives";
import { Editor } from "../../../../model/core/editor";
import {
	Query,
	allMatches,
	matchNote,
	replaceAll,
	replaceMatch,
	selectAllMatches,
	selectFirstMatch,
	selectMatch,
} from "../../../../model/navigation/find";
import { end, isEmpty, primaryRange, start } from "../../../../model/core/selection";

export interface Finder {
	shown: Accessor<boolean>;
	replacing: Accessor<boolean>;
	query: Accessor<string>;
	replacement: Accessor<string>;
	caseSensitive: Accessor<boolean>;
	wholeWord: Accessor<boolean>;
	note: Accessor<string>;
	searched: () => Query | null;
	matching: Accessor<Query | null>;
	attach: (input: TextInputHandle) => void;
	open: (replace: boolean) => void;
	close: () => void;
	again: (backwards: boolean) => void;
	search: (text: string) => void;
	toggleCase: () => void;
	toggleWord: () => void;
	selectAll: () => void;
	setReplacement: (text: string) => void;
	replace: () => void;
	replaceEvery: () => void;
}

function sameQuery(a: Query, b: Query): boolean {
	return a.text == b.text && a.caseSensitive == b.caseSensitive && a.wholeWord == b.wholeWord;
}

export function createFinder(editor: Editor): Finder {
	const doc = editor.doc;
	const [shown, setShown] = createSignal<boolean>(false);
	const [replacing, setReplacing] = createSignal<boolean>(false);
	const [query, setQuery] = createSignal<string>("");
	const [replacement, setReplacement] = createSignal<string>("");
	const [caseSensitive, setCaseSensitive] = createSignal<boolean>(editor.caseSensitive);
	const [wholeWord, setWholeWord] = createSignal<boolean>(false);
	const [note, setNote] = createSignal<string>("");
	let input: TextInputHandle | null = null;
	let open = false;
	let q: Query = { text: "", caseSensitive: editor.caseSensitive, wholeWord: false };
	let swap = "";
	const searched = (): Query | null => open && q.text != "" ? q : null;
	const matching = createMemo<Query | null>((): Query | null =>
		shown() && query() != "" ? { text: query(), caseSensitive: caseSensitive(), wholeWord: wholeWord() } : null,
		{ equals: (a: Query | null, b: Query | null): boolean => a === null || b === null ? a === b : sameQuery(a as Query, b as Query) },
	);
	const count = (): void => {
		if (searched() === null) {
			setNote("");
			return;
		}
		setNote(matchNote(doc.allMatches(q), editor.selections.primaryRange().start()));
	};
	const first = (): void => {
		if (searched() !== null) { const _hit = editor.selectFirstMatch(q); }
		count();
	};
	const show = (replace: boolean): void => {
		const s = editor.selections.primaryRange();
		if (!s.isEmpty() && doc.lineOf(s.start()) == doc.lineOf(s.end())) {
			q = { ...q, text: doc.slice(s.start(), s.end()) };
			setQuery(q.text);
		}
		open = true;
		setReplacing(replace);
		setShown(true);
		count();
		if (input !== null) { (input as TextInputHandle).focus(); }
	};
	return {
		shown,
		replacing,
		query,
		replacement,
		caseSensitive,
		wholeWord,
		note,
		searched,
		matching,
		attach: (handle: TextInputHandle): void => {
			input = handle;
			handle.focus();
		},
		open: show,
		close: (): void => {
			open = false;
			setShown(false);
			input = null;
		},
		again: (backwards: boolean): void => {
			if (searched() === null) { show(false); }
			else {
				const _hit = editor.selectMatch(q, backwards);
				count();
			}
		},
		search: (text: string): void => {
			q = { ...q, text };
			setQuery(text);
			first();
		},
		toggleCase: (): void => {
			q = { ...q, caseSensitive: !q.caseSensitive };
			editor.caseSensitive = q.caseSensitive;
			setCaseSensitive(q.caseSensitive);
			first();
		},
		toggleWord: (): void => {
			q = { ...q, wholeWord: !q.wholeWord };
			setWholeWord(q.wholeWord);
			first();
		},
		selectAll: (): void => {
			if (searched() !== null) { const _n = editor.selectAllMatches(q); }
		},
		setReplacement: (text: string): void => {
			swap = text;
			setReplacement(text);
		},
		replace: (): void => {
			if (searched() === null) { return; }
			const _hit = editor.replaceMatch(q, swap);
			count();
		},
		replaceEvery: (): void => {
			if (searched() === null) { return; }
			const n = editor.replaceAll(q, swap);
			setNote(n == 1 ? "1 replaced" : `${n} replaced`);
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { Document } from "../../../../model/core/document";

	test "the query matched follows the bar while it is open, and the note says which match the cursor is on" {
		const editor = new Editor(new Document("ab ab ab"));
		const finder = createRoot<Finder>((d: () => void): Finder => createFinder(editor));
		assert finder.matching() === null;
		finder.open(false);
		finder.search("ab");
		flush();
		assert (finder.matching() as Query).text == "ab" && finder.note() == "1 of 3";
		finder.toggleWord();
		flush();
		assert (finder.matching() as Query).wholeWord;
		finder.close();
		flush();
		assert finder.matching() === null;
	}
}
