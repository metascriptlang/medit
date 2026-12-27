import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor, accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { TextInputHandle, View } from "../../../../../../neon/src/components/primitives";
import { Query } from "../../../../model/navigation/find";
import { Hit, ProjectResults } from "../../../../model/workspace/projectSearch";
import { ListKey, listKeyOf, moveOf } from "../../../../input/listKeys";
import { MenuMove } from "../../../../model/lists/menu";
import { keyPress, searchKey, useKeys, withAlt } from "../../../keys";
import { FOREGROUND, GAP, MATCH, MUTED, useLook } from "../../../theme";
import { Backdrop, keepFocus } from "../../ui/backdrop";
import { Field } from "../../ui/field";
import { focusWhenShown } from "../../ui/focus";
import { GroupList } from "../../ui/groupList";
import { Panel } from "../../ui/panel";
import { LineRow, Row } from "../../content/lineRow";
import { fitted, headerRow, toggleSpan } from "../../content/rowSpans";
import { SearchService } from "./searchService";

export const SEARCH_ROWS: int32 = 10;

export function hitRow(hit: Hit, columns: int32): Row {
	const text = hit.text.replaceAll("\t", " ");
	const from = Math.min(hit.from - hit.textFrom, text.byteLength as int32);
	const to = Math.min(hit.to - hit.textFrom, text.byteLength as int32);
	return fitted([
		{ text: `  ${hit.line + 1}: `, style: { color: MUTED } },
		{ text: text.byteSlice(0, from), style: { color: FOREGROUND } },
		{ text: text.byteSlice(from, to), style: { color: FOREGROUND, backgroundColor: MATCH } },
		{ text: text.byteSlice(to, text.byteLength), style: { color: FOREGROUND } },
	], columns);
}

export function searchNote(r: ProjectResults | null): string {
	if (r === null) { return "Enter searches the project"; }
	const found = r as ProjectResults;
	if (found.matches == 0) { return "no matches"; }
	const counted = `${found.matches} ${found.matches == 1 ? "match" : "matches"} in ${found.files.length} ${found.files.length == 1 ? "file" : "files"}`;
	return found.limitReached ? `${counted} · limit reached` : counted;
}

export function SearchPanel(props: {
	open: Accessor<boolean>;
	service: SearchService;
	shown: (key: string) => string;
	onClose: () => void;
}): NeonNode {
	const s = props.service;
	const look = useLook();
	const keys = useKeys();
	const [query, setQuery] = createSignal<string>("");
	const [caseSensitive, setCaseSensitive] = createSignal<boolean>(false);
	const [wholeWord, setWholeWord] = createSignal<boolean>(false);

	const wanted = (text: string, cased: boolean, whole: boolean): Query => ({ text, caseSensitive: cased, wholeWord: whole });

	const rerun = (cased: boolean, whole: boolean): void => {
		if (s.results() !== null && query().byteLength > 0) { s.run(wanted(query(), cased, whole)); }
	};
	const flipCase = (): void => {
		const cased = !caseSensitive();
		setCaseSensitive(cased);
		rerun(cased, wholeWord());
	};
	const flipWord = (): void => {
		const whole = !wholeWord();
		setWholeWord(whole);
		rerun(caseSensitive(), whole);
	};

	const note = createMemo<Row>((): Row => ({
		spans: [
			toggleSpan(look, "Aa", caseSensitive(), flipCase),
			{ text: " " },
			toggleSpan(look, "Word", wholeWord(), flipWord),
			{ text: `   ${searchNote(s.results())}`, style: { color: MUTED } },
		],
	}));

	const key = (e: NeonEvent): void => {
		match (searchKey(e, keys)) {
			"F3" => {
				const _stepped = s.step(!e.shiftKey);
				return;
			}
			"c" when withAlt(e, keys) => {
				flipCase();
				return;
			}
			"w" when withAlt(e, keys) => {
				flipWord();
				return;
			}
			_ => {}
		}
		const k = listKeyOf(keyPress(e, keys).key);
		if (k === null) { return; }
		match (k as ListKey) {
			ListKey.Cancel => { props.onClose(); }
			ListKey.Confirm => {
				const q = wanted(query(), caseSensitive(), wholeWord());
				if (s.stale(q)) { s.run(q); } else { s.openSelected(); }
			}
			_ => { s.move(moveOf(k as ListKey) as MenuMove); }
		}
	};

	const hits = GroupList<Hit>({
		groups: s.groups,
		selected: s.selected,
		capacity: accessor((): int32 => SEARCH_ROWS),
		header: (k: string, count: int32, columns: int32): Row => headerRow(look, props.shown(k), count, columns),
		item: hitRow,
		onPick: s.pick,
	});

	return <Panel shown={props.open()}>
		<Backdrop />
		<Field
			value={query()}
			placeholder="Search the project"
			ref={(input: TextInputHandle): void => { focusWhenShown(props.open, (): void => { input.focus(); }); }}
			onChangeText={(text: string): void => { setQuery(text); }}
			onKeyDown={key}
		/>
		<View style={{ marginTop: GAP }} onPointerDown={keepFocus}>
			<LineRow row={note()} />
			{hits}
		</View>
	</Panel>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../../neon/src/render/event";
	import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
	import { Style } from "../../../../../../neon/src/render/style";
	import { fireEventWith } from "../../../../../../neon/src/render/host";
	import { mounted, textsIn } from "../../ui/testing";
	import { createSearchService } from "./searchService";

	function textOf(r: Row): string {
		let out = "";
		for (const span of r.spans) { out += span.text; }
		return out;
	}

	function resultsOf(): ProjectResults {
		const hit = (line: int32, from: int32, text: string): Hit => ({ line, from, to: from + 3, text, textFrom: 0 });
		return {
			files: [
				{ key: "a.ms", hits: [hit(0, 4, "let cat;"), hit(4, 0, "cat")] },
				{ key: "b.ms", hits: [hit(9, 1, "\tcat")] },
			],
			matches: 3,
			limitReached: false,
		};
	}

	function keyDown(key: string): NeonEvent {
		return { ...neonEvent("keydown"), key };
	}

	test "a hit row shows its line number, then the line with its match marked" {
		const r = hitRow({ line: 11, from: 5, to: 8, text: "\tlet cat = 1;", textFrom: 0 }, 20);
		assert textOf(r) == "  12:  let cat = 1; ";
		const marked = r.spans.filter((span: TextSpan): boolean => span.style !== null && span.style !== undefined && (span.style as Style).backgroundColor == MATCH);
		assert marked.length == 1 && marked[0].text == "cat";
		assert textOf(hitRow({ line: 0, from: 0, to: 3, text: "cat and a long tail", textFrom: 0 }, 12)) == "  1: cat an…";
	}

	test "the note counts matches and files and says when the limit cut the search" {
		assert searchNote(null) == "Enter searches the project";
		const r = resultsOf();
		assert searchNote(r) == "3 matches in 2 files";
		assert searchNote({ ...r, limitReached: true }) == "3 matches in 2 files · limit reached";
		assert searchNote({ files: [], matches: 0, limitReached: false }) == "no matches";
	}

	test "Enter searches, the hits list under their files, a toggle searches again and Escape closes" {
		const [open, _setOpen] = createSignal<boolean>(true, { equals: false });
		const asked: Query[] = [];
		const opened: string[] = [];
		let closed = 0;
		const service = createSearchService(open, (q: Query): ProjectResults => {
			asked.push(q);
			return resultsOf();
		}, (key: string, hit: Hit): void => { opened.push(key); });
		const root = mounted(<SearchPanel open={open()} service={service} shown={(k: string): string => k} onClose={(): void => { closed += 1; }} />);
		const panel = root.children[0];
		const field = panel.children[1];
		const layout: NeonEvent = { ...neonEvent("layout"), width: 300 };
		fireEventWith(panel.children[2].children[1], "onLayout", layout);
		assert textsIn(root)[0].startsWith("Aa Word   Enter searches the project");
		const typed: NeonEvent = { ...neonEvent("change"), value: "cat" };
		fireEventWith(field, "onChangeText", typed);
		flush();
		fireEventWith(field, "onKeyDown", keyDown("Enter"));
		flush();
		const shown = textsIn(root);
		assert asked.length == 1 && shown[0].includes("3 matches in 2 files") && shown[1].startsWith("a.ms  2") && shown[4].startsWith("b.ms  1");
		const altC: NeonEvent = { ...keyDown("c"), altKey: true };
		fireEventWith(field, "onKeyDown", altC);
		flush();
		assert asked.length == 2 && asked[1].caseSensitive;
		fireEventWith(field, "onKeyDown", keyDown("Enter"));
		assert opened.length == 1 && opened[0] == "a.ms";
		fireEventWith(field, "onKeyDown", keyDown("Escape"));
		assert closed == 1;
	}
}
