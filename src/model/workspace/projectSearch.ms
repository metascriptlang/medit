import { Document } from "../core/document";
import { Query, allMatches } from "../navigation/find";
import { isTrail } from "../../text/clusters";
import { Groups } from "../lists/groupedRows";
import { MenuMove } from "../lists/menu";

export const MAX_RESULT_FILES: int32 = 5000;
export const MAX_RESULT_HITS: int32 = 10000;
export const HIT_TEXT_BYTES: int32 = 240;
const HIT_LEAD_BYTES: int32 = 40;
const BINARY_PROBE_BYTES: int32 = 8000;

export struct Hit {
	line: int32;
	from: int32;
	to: int32;
	text: string;
	textFrom: int32;
}

export struct FileHits {
	key: string;
	hits: Hit[];
}

export struct ProjectResults {
	files: FileHits[];
	matches: int32;
	limitReached: boolean;
}

function startOf(line: string, at: int32): int32 {
	let start = at;
	while (start > 0 && isTrail(line.byteAt(start))) { start -= 1; }
	return start;
}

function indentEnd(line: string): int32 {
	let at = 0;
	while (at < line.byteLength && (line.byteAt(at) == " ".code || line.byteAt(at) == "\t".code)) { at += 1; }
	return at;
}

export function hitOn(lineNumber: int32, line: string, from: int32, to: int32): Hit {
	let textFrom = Math.min(indentEnd(line), from);
	if (to - textFrom > HIT_TEXT_BYTES) { textFrom = startOf(line, Math.max(textFrom, from - HIT_LEAD_BYTES)); }
	const textTo = startOf(line, Math.min(line.byteLength as int32, textFrom + HIT_TEXT_BYTES));
	return { line: lineNumber, from, to, text: line.byteSlice(textFrom, textTo), textFrom };
}

export function looksBinary(text: string): boolean {
	return text.byteSlice(0, Math.min(text.byteLength as int32, BINARY_PROBE_BYTES)).byteIndexOf("\u0000") >= 0;
}

export function hitsIn(doc: Document, q: Query, room: int32): [Hit[], boolean] {
	const found = doc.allMatches(q);
	const hits: Hit[] = [];
	let lineNumber = -1;
	let start = 0;
	let line = "";
	for (const at of found) {
		if ((hits.length as int32) == room) { break; }
		if (lineNumber < 0 || at > doc.lineEnd(lineNumber)) {
			lineNumber = doc.lineOf(at);
			start = doc.lineStart(lineNumber);
			line = doc.line(lineNumber);
		}
		hits.push(hitOn(lineNumber, line, at - start, Math.min(line.byteLength as int32, at - start + (q.text.byteLength as int32))));
	}
	return [hits, found.length > hits.length];
}

function gathered(keys: string[], hitsOf: (key: string, room: int32) => [Hit[], boolean]): ProjectResults {
	const files: FileHits[] = [];
	let matches = 0;
	for (const key of keys) {
		if ((files.length as int32) == MAX_RESULT_FILES || matches == MAX_RESULT_HITS) {
			return { files, matches, limitReached: true };
		}
		const [hits, cut] = hitsOf(key, MAX_RESULT_HITS - matches);
		if (hits.length > 0) {
			files.push({ key, hits });
			matches += hits.length as int32;
		}
		if (cut) { return { files, matches, limitReached: true }; }
	}
	return { files, matches, limitReached: false };
}

export function searchProject(
	keys: string[],
	openDoc: (key: string) => Document | null,
	readText: (key: string) => string | null,
	q: Query,
): ProjectResults {
	return gathered(keys, (key: string, room: int32): [Hit[], boolean] => {
		const open = openDoc(key);
		if (open !== null) { return hitsIn(open as Document, q, room); }
		const text = readText(key);
		if (text === null || looksBinary(text as string)) { return [[], false]; }
		return hitsIn(new Document(text as string), q, room);
	});
}

export function withOpenFiles(
	found: ProjectResults,
	keys: string[],
	openDoc: (key: string) => Document | null,
	q: Query,
): ProjectResults {
	const onDisk = new Map<string, Hit[]>();
	for (const f of found.files) { onDisk.set(f.key, f.hits); }
	const merged = gathered(keys, (key: string, room: int32): [Hit[], boolean] => {
		const open = openDoc(key);
		if (open !== null) { return hitsIn(open as Document, q, room); }
		const hits = onDisk.get(key);
		if (hits === undefined) { return [[], false]; }
		const all = hits as Hit[];
		return [all.slice(0, room), all.length > room];
	});
	return { ...merged, limitReached: merged.limitReached || found.limitReached };
}

export function hitGroups(r: ProjectResults): Groups<Hit> {
	return new Groups<Hit>(r.files.map((f: FileHits): string => f.key), r.files.map((f: FileHits): Hit[] => f.hits));
}

export function sameQuery(a: Query | null, b: Query): boolean {
	if (a === null) { return false; }
	const q = a as Query;
	return q.text == b.text && q.caseSensitive == b.caseSensitive && q.wholeWord == b.wholeWord;
}

// The hit a step opens: the selected one first, while it has not been opened going forward.
export function steppedHit(groups: Groups<Hit>, k: int32, opened: boolean, forward: boolean): int32 {
	if (!opened && forward) { return k; }
	return groups.moved(k, forward ? MenuMove.Next : MenuMove.Previous);
}

function noOpen(key: string): Document | null { return null; }

function filesOf(texts: Map<string, string>): (key: string) => string | null {
	return (key: string): string | null => {
		const text = texts.get(key);
		return text === undefined ? null : text as string;
	};
}

test "results keep the given file order, one group per file with its hits by line" {
	const disk = new Map<string, string>();
	disk.set("b.ms", "let cat = 1;\nno\ncat(cat);\n");
	disk.set("a.ms", "nothing here\n");
	disk.set("c.ms", "\tcat\n");
	const r = searchProject(["b.ms", "a.ms", "c.ms", "gone.ms"], noOpen, filesOf(disk), { text: "cat", caseSensitive: true, wholeWord: false });
	assert r.files.length == 2 && r.files[0].key == "b.ms" && r.files[1].key == "c.ms";
	assert r.matches == 4 && !r.limitReached;
	const b = r.files[0].hits;
	assert b.length == 3;
	assert b[0].line == 0 && b[0].from == 4 && b[0].to == 7 && b[0].text == "let cat = 1;" && b[0].textFrom == 0;
	assert b[1].line == 2 && b[1].from == 0 && b[2].line == 2 && b[2].from == 4 && b[2].text == "cat(cat);";
	const c = r.files[1].hits[0];
	assert c.text == "cat" && c.textFrom == 1 && c.from == 1;
}

test "an open file is searched from its unsaved text, not from disk" {
	const disk = new Map<string, string>();
	disk.set("a.ms", "old needle\n");
	disk.set("b.ms", "needle on disk\n");
	const edited = new Document("first line\nthe needle moved\n");
	const open = (key: string): Document | null => key == "a.ms" ? edited : null;
	const r = searchProject(["a.ms", "b.ms"], open, filesOf(disk), { text: "needle", caseSensitive: true, wholeWord: false });
	assert r.files.length == 2 && r.files[0].hits[0].line == 1 && r.files[0].hits[0].text == "the needle moved";
	const fromDisk = searchProject(["a.ms", "b.ms"], noOpen, filesOf(disk), { text: "needle", caseSensitive: true, wholeWord: false });
	const merged = withOpenFiles(fromDisk, ["a.ms", "b.ms"], open, { text: "needle", caseSensitive: true, wholeWord: false });
	assert merged.files.length == 2 && merged.files[0].hits[0].line == 1 && merged.files[1].key == "b.ms";
	const gone = withOpenFiles(fromDisk, ["a.ms", "b.ms"], (key: string): Document | null => key == "b.ms" ? new Document("none") : null, { text: "needle", caseSensitive: true, wholeWord: false });
	assert gone.files.length == 1 && gone.files[0].key == "a.ms" && gone.files[0].hits[0].text == "old needle";
}

test "case and whole word follow the query" {
	const disk = new Map<string, string>();
	disk.set("a.ms", "Cat cat concat CAT\n");
	const keys = ["a.ms"];
	assert searchProject(keys, noOpen, filesOf(disk), { text: "cat", caseSensitive: false, wholeWord: false }).matches == 4;
	assert searchProject(keys, noOpen, filesOf(disk), { text: "cat", caseSensitive: true, wholeWord: false }).matches == 2;
	const words = searchProject(keys, noOpen, filesOf(disk), { text: "cat", caseSensitive: false, wholeWord: true });
	assert words.matches == 3 && words.files[0].hits[2].from == 15;
}

test "a hit on a non-ASCII line names bytes within the line" {
	const disk = new Map<string, string>();
	disk.set("v.ms", "x\n  const đích = \"đích\";\n");
	const r = searchProject(["v.ms"], noOpen, filesOf(disk), { text: "đích", caseSensitive: true, wholeWord: false });
	const hits = r.files[0].hits;
	assert hits.length == 2 && hits[0].line == 1 && hits[0].from == 8 && hits[0].to == 8 + "đích".byteLength;
	assert hits[0].textFrom == 2 && hits[0].text == "const đích = \"đích\";";
	assert hits[1].text.byteSlice(hits[1].from - hits[1].textFrom, hits[1].to - hits[1].textFrom) == "đích";
}

test "a long line is cut around its match on a character boundary" {
	const line = "ệ".repeat(200) + "needle" + "x".repeat(400);
	const hit = hitOn(0, line, 600, 606);
	assert hit.textFrom == 558 && hit.text.byteLength <= HIT_TEXT_BYTES;
	assert hit.text.byteSlice(hit.from - hit.textFrom, hit.to - hit.textFrom) == "needle";
	assert hitOn(0, "short needle", 6, 12).text == "short needle";
}

test "the search stops at the match limit and at the file limit" {
	const disk = new Map<string, string>();
	disk.set("many", "a ".repeat(MAX_RESULT_HITS - 1));
	disk.set("more", "a a a");
	disk.set("after", "a");
	const r = searchProject(["many", "more", "after"], noOpen, filesOf(disk), { text: "a", caseSensitive: true, wholeWord: false });
	assert r.limitReached && r.matches == MAX_RESULT_HITS && r.files.length == 2 && r.files[1].hits.length == 1;
	const keys: string[] = [];
	for (let i = 0; i <= MAX_RESULT_FILES; i++) { keys.push(`f${i}`); }
	const everywhere = searchProject(keys, noOpen, (key: string): string | null => "a", { text: "a", caseSensitive: true, wholeWord: false });
	assert everywhere.limitReached && everywhere.files.length == MAX_RESULT_FILES;
	const exact = new Map<string, string>();
	exact.set("one", "a");
	assert !searchProject(["one"], noOpen, filesOf(exact), { text: "a", caseSensitive: true, wholeWord: false }).limitReached;
}

test "the hits are grouped under their files, a group per file" {
	const disk = new Map<string, string>();
	disk.set("a", "x x");
	disk.set("b", "x");
	const g = hitGroups(searchProject(["a", "b"], noOpen, filesOf(disk), { text: "x", caseSensitive: true, wholeWord: false }));
	assert g.count == 3 && g.rowCount() == 5 && g.keyOf(2) == "b" && g.item(1).from == 2 && g.rowOf(2) == 4;
}

test "a file with a NUL byte near its start is taken as binary and skipped" {
	const disk = new Map<string, string>();
	disk.set("img", "PNG\u0000needle");
	disk.set("src", "needle");
	const r = searchProject(["img", "src"], noOpen, filesOf(disk), { text: "needle", caseSensitive: true, wholeWord: false });
	assert r.files.length == 1 && r.files[0].key == "src";
}

test "a step opens the selected hit first, then moves, and wraps at either end" {
	const hit: Hit = { line: 0, from: 0, to: 1, text: "a", textFrom: 0 };
	const g = new Groups<Hit>(["a", "b"], [[hit, hit], [hit]]);
	assert steppedHit(g, 0, false, true) == 0 && steppedHit(g, 0, true, true) == 1;
	assert steppedHit(g, 2, true, true) == 0 && steppedHit(g, 0, false, false) == 2;
}

test "a query is the same only in its text and both toggles" {
	const q: Query = { text: "cat", caseSensitive: false, wholeWord: false };
	assert sameQuery(q, { text: "cat", caseSensitive: false, wholeWord: false });
	assert !sameQuery(null, q) && !sameQuery(q, { text: "cat", caseSensitive: true, wholeWord: false });
	assert !sameQuery(q, { text: "cats", caseSensitive: false, wholeWord: false });
}

when (testBuild) {
	import { readFile } from "std/fs";

	struct SearchCase {
		name: string;
		text: string;
		query: string;
		caseSensitive: boolean;
		wholeWord: boolean;
		room: int32;
		cut: boolean;
		hits: Hit[];
	}

	struct SearchCases {
		cases: SearchCase[];
	}

	test "the bridge's search cases give the same hits here" {
		const read = readFile("src/model/workspace/projectSearchCases.json");
		assert read.ok;
		const parsed = JSON.parse<SearchCases>(read.ok ? read.value : "");
		assert parsed.ok;
		const wrong: string[] = [];
		for (const k of parsed.ok ? parsed.value.cases : []) {
			const q: Query = { text: k.query, caseSensitive: k.caseSensitive, wholeWord: k.wholeWord };
			const [hits, cut] = hitsIn(new Document(k.text), q, k.room);
			let same = cut == k.cut && hits.length == k.hits.length;
			for (let i = 0; same && i < hits.length; i++) { same = hits[i] == k.hits[i]; }
			if (!same) { wrong.push(`${k.name}: ${JSON.stringify(hits)}`); }
		}
		for (const line of wrong) { console.log(line); }
		assert parsed.ok && parsed.value.cases.length > 0 && wrong.length == 0;
	}
}
