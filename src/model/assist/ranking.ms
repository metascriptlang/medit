import { Choice, Completion } from "./completion";
import { FuzzyMatch, charsOf, fuzzyMatch, isDigit, isLower, isUpper, lowered } from "../../text/fuzzy";

const KIND_KEYWORD: int32 = 14;
const KIND_VARIABLE: int32 = 6;
const KIND_CONSTANT: int32 = 21;
const KIND_PROPERTY: int32 = 10;
const OTHER_KIND_KEY: int32 = 4;
const MAX_MATCHES: int32 = 1000;

struct Ranked {
	choice: Choice;
	score: float64;
	wordStart: boolean;
	exact: boolean;
	exactCase: int32;
	sortText: string | null;
	kindKey: int32;
	label: string;
}

function kindKey(kind: int32): int32 {
	if (kind == KIND_KEYWORD) { return 0; }
	if (kind == KIND_VARIABLE) { return 1; }
	if (kind == KIND_CONSTANT) { return 2; }
	if (kind == KIND_PROPERTY) { return 3; }
	return OTHER_KIND_KEY;
}

function alphanumeric(c: string): boolean {
	return isDigit(c) || isUpper(c) || isLower(c) || c.byteAt(0) >= 0x80;
}

function startsAWord(text: string, first: string): boolean {
	const chars = charsOf(text).text;
	for (let i = 0; i < (chars.length as int32); i++) {
		const boundary = i == 0
			|| (!isUpper(chars[i - 1]) && isUpper(chars[i]))
			|| (!alphanumeric(chars[i - 1]) && alphanumeric(chars[i]));
		if (boundary && lowered(chars[i]) == first) { return true; }
	}
	return false;
}

function exactCaseCount(query: string, text: string, positions: int32[]): int32 {
	const q = charsOf(query).text;
	let count = 0;
	for (let k = 0; k < (positions.length as int32) && k < (q.length as int32); k++) {
		if (charsOf(text.byteSlice(positions[k], text.byteLength)).text[0] == q[k]) { count += 1; }
	}
	return count;
}

function compareText(a: string, b: string): int32 {
	return a < b ? -1 : a > b ? 1 : 0;
}

function comparePositions(a: int32[], b: int32[]): int32 {
	for (let k = 0; k < (a.length as int32) && k < (b.length as int32); k++) {
		if (a[k] != b[k]) { return a[k] < b[k] ? -1 : 1; }
	}
	return (a.length as int32) - (b.length as int32);
}

function compareRanked(a: Ranked, b: Ranked): number {
	if (a.wordStart != b.wordStart) { return a.wordStart ? -1 : 1; }
	if (!a.wordStart) {
		if (a.score != b.score) { return a.score > b.score ? -1 : 1; }
		return a.choice.index - b.choice.index;
	}
	if (a.exact != b.exact) { return a.exact ? -1 : 1; }
	if (a.score != b.score) { return a.score > b.score ? -1 : 1; }
	const positions = comparePositions(a.choice.positions, b.choice.positions);
	if (positions != 0) { return positions; }
	if (a.exactCase != b.exactCase) { return b.exactCase - a.exactCase; }
	if (a.sortText !== b.sortText) {
		if (a.sortText === null) { return -1; }
		if (b.sortText === null) { return 1; }
		const sorted = compareText(a.sortText as string, b.sortText as string);
		if (sorted != 0) { return sorted; }
	}
	if (a.kindKey != b.kindKey) { return a.kindKey - b.kindKey; }
	const label = compareText(a.label, b.label);
	return label != 0 ? label : a.choice.index - b.choice.index;
}

// The completions whose filter text holds the query's characters in order, best first:
// those where the query's first character starts a word of the candidate, ranked by an exact
// match, the score, earlier match positions, characters matched in the query's case, the
// server's sort text, the kind and the label; the rest follow by score.
export function ranked(items: Completion[], query: string): Choice[] {
	const q = charsOf(query).text;
	const smartCase = q.some((c: string): boolean => isUpper(c));
	const first = q.length == 0 ? "" : lowered(q[0]);
	let found: Ranked[] = [];
	for (let i = 0; i < (items.length as int32); i++) {
		const c = items[i];
		const m = fuzzyMatch(query, c.filterText, smartCase);
		if (m === null) { continue; }
		const hit = m as FuzzyMatch;
		found.push({
			choice: { index: i, positions: hit.positions },
			score: hit.score,
			wordStart: first == "" || startsAWord(c.filterText, first),
			exact: c.filterText == query,
			exactCase: exactCaseCount(query, c.filterText, hit.positions),
			sortText: c.sortText,
			kindKey: kindKey(c.kind),
			label: c.label,
		});
	}
	if ((found.length as int32) > MAX_MATCHES) {
		found.sort((a: Ranked, b: Ranked) => a.score != b.score ? (a.score > b.score ? -1 : 1) : a.choice.index - b.choice.index);
		found = found.slice(0, MAX_MATCHES);
	}
	found.sort((a: Ranked, b: Ranked) => compareRanked(a, b));
	return found.map((r: Ranked): Choice => r.choice);
}

when (testBuild) {
	import { completionItem } from "./completion";

	function labels(items: Completion[], query: string): string {
		return ranked(items, query).map((c: Choice): string => items[c.index].label).join(",");
	}

	test "a match at a word start ranks first, then by score, positions, case and sort text" {
		const items = [completionItem("isLogged", null, 6), completionItem("log", "2", 3), completionItem("logger", "1", 3), completionItem("Log", "2", 3), completionItem("blog", null, 6)];
		assert labels(items, "log") == "log,logger,Log,isLogged,blog";
		assert labels(items, "Log") == "Log,isLogged,logger,log,blog";
		assert labels(items, "lg") == "logger,log,Log,isLogged,blog";
		assert labels(items, "") == "blog,isLogged,logger,Log,log";
		assert labels(items, "xq") == "";
	}
}
