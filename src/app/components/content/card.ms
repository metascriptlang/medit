import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { Diagnostic } from "../../../model/assist/diagnostics";
import { HoverLine, LineKind, hoverOf } from "../../../view/markdown";
import { Tone } from "../../../view/tone";
import { Look } from "../../theme";
import { POPUP_INSET } from "../ui/popup";
import { Row } from "./lineRow";

const MAX_COLUMNS: int32 = 80;
const MAX_ROWS: int32 = 16;

export struct Card {
	rows: Row[];
	columns: int32;
}

export type Highlight = (source: string, language: string) => Tone[] | null;

function line(text: string, color: string): Row {
	return { spans: [{ text, style: { color } }] };
}

// A code line in its tones, or plain, with the bytes `mark` covers of its block's source underlined.
function toned(look: Look, l: HoverLine, source: string, tones: Tone[] | null, mark: int32[]): Row {
	const end = l.at + (l.text.byteLength as int32);
	const marked = (k: int32): boolean => mark.length == 2 && k >= mark[0] && k < mark[1];
	const alike = (a: int32, b: int32): boolean =>
		marked(a) == marked(b) && (tones === null || (tones as Tone[])[a] == (tones as Tone[])[b]);
	const spans: TextSpan[] = [];
	let from = l.at;
	while (from < end) {
		let to = from + 1;
		while (to < end && alike(to, from)) { to++; }
		const color = tones === null ? look.foreground : look.tone((tones as Tone[])[from]);
		const text = source.byteSlice(from, to);
		spans.push(marked(from)
			? { text, style: { color, textDecorationLine: "underline", textDecorationColor: color } }
			: { text, style: { color } });
		from = to;
	}
	return spans.length == 0 ? line("", look.foreground) : { spans };
}

function widthOf(r: Row): int32 {
	let n = 0;
	for (const s of r.spans) { n += s.text.length as int32; }
	return n;
}

// `emphasis`, a byte range of the first code block, is underlined.
export function cardOf(look: Look, diagnostics: Diagnostic[], markdown: string, columns: int32, highlight: Highlight, emphasis: int32[] = []): Card {
	const width = Math.max(1, Math.min(MAX_COLUMNS, columns - 2 * POPUP_INSET));
	const problems: Row[] = [];
	for (const d of diagnostics) {
		const color = look.severity(d.severity);
		for (const l of hoverOf(d.message, width).lines) { problems.push(line(l.text, color)); }
	}
	const hover = hoverOf(markdown, width);
	const tones: (Tone[] | null)[] = [];
	for (const b of hover.blocks) { tones.push(highlight(b.source, b.language)); }
	const info: Row[] = [];
	for (const l of hover.lines) {
		if (l.kind == LineKind.Code) {
			info.push(toned(look, l, hover.blocks[l.block].source, tones[l.block], l.block == 0 ? emphasis : []));
		} else {
			info.push(line(l.text, look.muted));
		}
	}
	let widest = 0;
	for (const r of problems.concat(info)) { widest = Math.max(widest, widthOf(r)); }
	const rule = "─".repeat(widest);
	for (let i = 0; i < (info.length as int32); i++) {
		if (hover.lines[i].kind == LineKind.Rule) { info[i] = line(rule, look.muted); }
	}
	const rows = problems.length > 0 && info.length > 0
		? problems.concat([line(rule, look.muted)]).concat(info)
		: problems.concat(info);
	return { rows: rows.slice(0, MAX_ROWS), columns: widest };
}

when (testBuild) {
	import { Severity } from "../../../model/assist/diagnostics";
	import { DEFAULT_LOOK, colorOf } from "../../theme";

	test "a card stacks diagnostics over the hover text under a rule" {
		const d: Diagnostic = { from: 0, to: 1, severity: Severity.Error, message: "bad", source: "", unnecessary: false, raw: "" };
		const plain = (source: string, language: string): Tone[] | null => null;
		const card = cardOf(DEFAULT_LOOK, [d], "```ms\nlet x: int32\n```", 40, plain);
		assert card.rows.length == 3;
		assert card.rows[0].spans[0].text == "bad";
		assert card.rows[2].spans[0].text == "let x: int32";
		assert card.columns == 12 && card.rows[1].spans[0].text == "─".repeat(12);
	}

	test "a rule spans the widest line, and a highlighted block colours its code by tone" {
		const keyword = (source: string, language: string): Tone[] | null => {
			if (language != "ms") { return null; }
			const tones: Tone[] = [];
			for (let i = 0; i < (source.byteLength as int32); i++) { tones.push(i < 3 ? Tone.Keyword : Tone.Plain); }
			return tones;
		};
		const card = cardOf(DEFAULT_LOOK, [], "```ms\nlet x\n```\n---\nabc", 40, keyword);
		assert card.columns == 5;
		assert card.rows[0].spans.length == 2;
		assert card.rows[0].spans[0].text == "let" && card.rows[0].spans[0].style.color == colorOf(Tone.Keyword);
		assert card.rows[0].spans[1].text == " x";
		assert card.rows[1].spans[0].text == "─".repeat(5);
		assert card.rows[2].spans[0].text == "abc";
	}
}
