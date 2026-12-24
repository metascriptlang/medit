import { NeonEvent } from "../../../../../neon/src/render/event";
import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../neon/src/render/style";
import { clusterCellsIn, nextClusterIn } from "../../../text/clusters";
import { cellsOf, clipped } from "../../../view/cells";
import { Look } from "../../theme";
import { Row } from "./lineRow";

export struct Part {
	text: string;
	style: Style;
}

// The parts in order, each cut to the columns left, then spaces to fill the row, so a press
// anywhere along the row lands on a span.
export function fitted(parts: Part[], columns: int32): Row {
	const spans: TextSpan[] = [];
	let used = 0;
	for (const p of parts) {
		const shown = clipped(p.text, columns - used);
		if (shown.byteLength > 0) { spans.push({ text: shown, style: p.style }); }
		used += cellsOf(shown);
	}
	if (used < columns) { spans.push({ text: " ".repeat(columns - used) }); }
	return { spans };
}

// Spans of `text` in `base`, the clusters starting at `positions` (byte offsets, less `shift`)
// in `matched`; the cells they take.
export function matchedSpans(text: string, positions: int32[], shift: int32, base: Style, matched: Style, spans: TextSpan[]): int32 {
	const bytes = text.asBytes();
	const total = bytes.length as int32;
	let from = 0;
	let at = 0;
	let lit = false;
	let cells = 0;
	while (at < total) {
		const hit = shift >= 0 && positions.includes(at - shift);
		if (hit != lit && at > from) {
			spans.push({ text: text.byteSlice(from, at), style: lit ? matched : base });
			from = at;
		}
		lit = hit;
		cells += clusterCellsIn(bytes, at, cells);
		at = nextClusterIn(bytes, at);
	}
	if (at > from) { spans.push({ text: text.byteSlice(from, at), style: lit ? matched : base }); }
	return cells;
}

export function headerRow(look: Look, label: string, count: int32, columns: int32): Row {
	return fitted([{ text: label, style: { color: look.foreground } }, { text: `  ${count}`, style: { color: look.muted } }], columns);
}

export function toggleSpan(look: Look, label: string, on: boolean, flip: () => void): TextSpan {
	return { text: label, style: { color: on ? look.foreground : look.muted }, onPress: (e: NeonEvent): void => { flip(); } };
}

when (testBuild) {
	import { neonEvent } from "../../../../../neon/src/render/event";
	import { DEFAULT_LOOK, FOREGROUND, MUTED } from "../../theme";

	function textOf(r: Row): string {
		let out = "";
		for (const s of r.spans) { out += s.text; }
		return out;
	}

	test "a fitted row cuts each part to the columns left and pads the rest with spaces" {
		const muted: Style = { color: MUTED };
		assert textOf(fitted([{ text: "ab", style: muted }, { text: "cd", style: muted }], 6)) == "abcd  ";
		const cut = fitted([{ text: "abcdef", style: muted }, { text: "gh", style: muted }], 4);
		assert textOf(cut) == "abc…" && cut.spans.length == 1;
		assert textOf(fitted([{ text: "中文", style: muted }], 5)) == "中文 ";
	}

	test "matched clusters get the matched style and the count is in cells" {
		const base: Style = { color: FOREGROUND };
		const matched: Style = { color: FOREGROUND, textDecorationLine: "underline" };
		const spans: TextSpan[] = [];
		assert matchedSpans("中a文", [0, 4], 0, base, matched, spans) == 5;
		assert spans.length == 3 && spans[0].text == "中" && spans[0].style == matched && spans[1].text == "a" && spans[2].text == "文";
		const shifted: TextSpan[] = [];
		assert matchedSpans("xab", [0], 1, base, matched, shifted) == 3;
		assert shifted.length == 3 && shifted[1].text == "a" && shifted[1].style == matched;
		const unshifted: TextSpan[] = [];
		assert matchedSpans("ab", [0], -1, base, matched, unshifted) == 2 && unshifted.length == 1;
	}

	test "a header names its group and counts it, muted, across the row" {
		const r = headerRow(DEFAULT_LOOK, "src/a.ms", 3, 14);
		assert textOf(r) == "src/a.ms  3   " && r.spans[1].style.color == MUTED;
	}

	test "a toggle shows on in the foreground and flips when pressed" {
		let on = false;
		const span = toggleSpan(DEFAULT_LOOK, "Aa", on, (): void => { on = !on; });
		assert span.style.color == MUTED;
		(span.onPress as (e: NeonEvent) => void)(neonEvent("press"));
		assert on && toggleSpan(DEFAULT_LOOK, "Aa", on, (): void => {}).style.color == FOREGROUND;
	}
}
