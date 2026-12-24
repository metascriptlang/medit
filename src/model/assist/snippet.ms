import { isTrail } from "../../text/clusters";
import { isWordByte } from "../core/motion";

function characterEnd(s: string, at: int32): int32 {
	let end = at + 1;
	while (end < s.byteLength && isTrail(s.byteAt(end))) { end += 1; }
	return end;
}

function snippetPart(s: string, from: int32, nested: boolean): [string, int32] {
	let out = "";
	let k = from;
	const n = s.byteLength as int32;
	while (k < n) {
		const b = s.byteAt(k);
		if (b == "\\".code && k + 1 < n) {
			const end = characterEnd(s, k + 1);
			out += s.byteSlice(k + 1, end);
			k = end;
		} else if (nested && b == "}".code) {
			return [out, k + 1];
		} else if (b == "$".code && k + 1 < n && s.byteAt(k + 1) == "{".code) {
			let j = k + 2;
			while (j < n && (isWordByte(s.byteAt(j)))) { j += 1; }
			if (j < n && s.byteAt(j) == ":".code) {
				const [inner, after] = snippetPart(s, j + 1, true);
				out += inner;
				k = after;
			} else if (j < n && s.byteAt(j) == "|".code) {
				const close = s.byteIndexOf("|", j + 1);
				const choices = close < 0 ? "" : s.byteSlice(j + 1, close);
				const comma = choices.byteIndexOf(",");
				out += comma < 0 ? choices : choices.byteSlice(0, comma);
				k = close < 0 ? n : close + 2;
			} else {
				k = j < n ? j + 1 : n;
			}
		} else if (b == "$".code && k + 1 < n && isWordByte(s.byteAt(k + 1))) {
			k += 1;
			while (k < n && isWordByte(s.byteAt(k))) { k += 1; }
		} else {
			const end = characterEnd(s, k);
			out += s.byteSlice(k, end);
			k = end;
		}
	}
	return [out, k];
}

// A snippet's text with its tab stops, placeholders' markup and variables taken out.
export function snippetText(snippet: string): string {
	return snippetPart(snippet, 0, false)[0];
}

test "a snippet loses its tab stops and keeps placeholder and first choice text" {
	assert snippetText("log(${1:value})$0") == "log(value)";
	assert snippetText("for (${1:i} of ${2|xs,ys|}) {\n\t$0\n}") == "for (i of xs) {\n\t\n}";
	assert snippetText("a\\$b${1:x${2:y}}") == "a$bxy";
	assert snippetText("é${1:你好}\\ü") == "é你好ü";
}
