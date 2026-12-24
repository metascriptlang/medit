import { Document } from "../core/document";
import { isWordByte, wordAround } from "../core/motion";
import { Completion, queryAt } from "./completion";
import { charsOf, isDigit } from "../../text/fuzzy";

const WORD_LOOKUP_LINES: int32 = 5000;
const MIN_WORD_QUERY: int32 = 3;

export function bufferWords(doc: Document, offset: int32): Completion[] {
	const query = queryAt(doc, offset);
	if (query === null) { return []; }
	const typed = charsOf(query as string).text;
	if ((typed.length as int32) < MIN_WORD_QUERY) { return []; }
	const digits = typed.some((c: string): boolean => isDigit(c));
	const [from, to] = wordAround(doc, offset);
	const own = doc.slice(from, to);
	const line = doc.lineOf(offset);
	const text = doc.slice(
		doc.lineStart(Math.max(0, line - WORD_LOOKUP_LINES)),
		doc.lineEnd(Math.min(doc.lineCount() - 1, line + WORD_LOOKUP_LINES)),
	);
	const seen = new Set<string>();
	const words: Completion[] = [];
	const at = doc.version();
	const n = text.byteLength as int32;
	let start = -1;
	for (let k = 0; k <= n; k++) {
		if (k < n && isWordByte(text.byteAt(k))) {
			if (start < 0) { start = k; }
			continue;
		}
		if (start < 0) { continue; }
		const word = text.byteSlice(start, k);
		const lead = text.byteAt(start);
		start = -1;
		if (word == own || seen.has(word) || (!digits && lead >= "0".code && lead <= "9".code)) { continue; }
		seen.add(word);
		words.push({
			label: word, detail: "", documentation: "", filterText: word, sortText: null, kind: 0,
			deprecated: false, newText: word, replaceFrom: from, replaceTo: offset, insertTo: null, at,
			extra: [], extraAt: at, resolved: true, raw: "",
		});
	}
	return words;
}

test "buffer words offer the other words of the document once each, digits first only when typed" {
	const d = new Document("alpha alpine al1 9alp alp");
	assert bufferWords(d, 25).map((c: Completion): string => c.label).join(",") == "alpha,alpine,al1";
	assert bufferWords(d, 2).length == 0;
	const typedDigit = new Document("9cd abc ab9");
	assert bufferWords(typedDigit, 11).map((c: Completion): string => c.label).join(",") == "9cd,abc";
}
