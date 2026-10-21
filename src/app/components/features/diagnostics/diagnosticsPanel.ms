import { onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { List, createList } from "../../../../../../neon/src/core/list";
import { ForList, Show } from "../../../../../../neon/src/macros/ui/flow";
import { Text, View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Problem, Severity } from "../../../../model/assist/diagnostics";
import { FileProblems, ProblemList, firstLine, located, problemList, problemOfRow, rowCount, stepped } from "../../../../model/assist/problems";
import { FOREGROUND, MUTED, PANEL, SELECTION, severityColor } from "../../../theme";
import { Box, Overlay } from "../../ui/overlay";
import { PICKER_GAP, PICKER_PADDING } from "../../ui/picker";
import { LineRow, Row } from "../../content/lineRow";
import { cellsOf, clipped, scrolledTop } from "../completion/completionMenu";
import { fileHeaderRow } from "../search/searchPanel";

export const DIAGNOSTICS_ROWS: int32 = 10;

export interface DiagnosticsHandle {
	show: () => void;
	refresh: () => void;
}

function pushed(spans: TextSpan[], text: string, style: Style, room: int32): int32 {
	const shown = clipped(text, room);
	if (shown.byteLength > 0) { spans.push({ text: shown, style }); }
	return cellsOf(shown);
}

export function problemRow(p: Problem, columns: int32): Row {
	const spans: TextSpan[] = [];
	let used = pushed(spans, `  ${p.line + 1}:${p.character + 1} `, { color: MUTED }, columns);
	used += pushed(spans, p.severity == Severity.Error ? "error" : "warning", { color: severityColor(p.severity) }, columns - used);
	used += pushed(spans, ` ${firstLine(p.message).replaceAll("\t", " ")}`, { color: FOREGROUND }, columns - used);
	if (used < columns) { spans.push({ text: " ".repeat(columns - used) }); }
	return { spans };
}

export function problemRows(list: ProblemList, shown: (uri: string) => string, top: int32, count: int32, columns: int32): Row[] {
	const rows: Row[] = [];
	let row = 0;
	for (const f of list.files) {
		if (row >= top + count) { break; }
		const n = f.problems.length as int32;
		if (row + n >= top) {
			if (row >= top) { rows.push(fileHeaderRow(shown(f.uri), n, columns)); }
			for (let i = Math.max(0, top - row - 1); i < n && (rows.length as int32) < count; i++) {
				rows.push(problemRow(f.problems[i], columns));
			}
		}
		row += 1 + n;
	}
	return rows;
}

function counted(n: int32, what: string): string {
	return `${n} ${what}${n == 1 ? "" : "s"}`;
}

export function diagnosticsNote(list: ProblemList): string {
	if (list.count == 0) { return "no problems"; }
	return `${counted(list.tally.errors, "error")} · ${counted(list.tally.warnings, "warning")}`;
}

const NO_BOX: Box = { x: 0, y: 0, width: 0, height: 0, color: "" };

export function DiagnosticsPanel(props: {
	cellWidth: Accessor<float64>;
	rowHeight: Accessor<float64>;
	files: () => FileProblems[];
	shown: (uri: string) => string;
	open: (uri: string, p: Problem) => void;
	closed: () => void;
	handle: (h: DiagnosticsHandle) => void;
}): NeonNode {
	const [showing, setShowing] = createSignal<boolean>(false);
	const [note, setNote] = createSignal<string>("");
	const [picked, setPicked] = createSignal<Box>(NO_BOX);
	const lines: List<Row> = createList<Row>([]);
	let panel: ViewHandle | null = null;
	let width = 0.0;
	let list: ProblemList = { files: [], count: 0, tally: { errors: 0, warnings: 0 } };
	let selected = -1;
	let top = 0;

	const columns = (): int32 => props.cellWidth() <= 0 ? 0 : Math.floor(width / props.cellWidth()) as int32;

	let paint: () => void = (): void => {};

	const listed = (): void => {
		list = problemList(props.files(), props.shown);
		selected = list.count == 0 ? -1 : Math.max(0, Math.min(selected, list.count - 1));
		paint();
	};

	const openSelected = (): void => {
		if (selected < 0) { return; }
		const at = located(list, selected);
		props.open(at.uri, at.problem);
	};

	const pressable = (row: Row, at: int32): Row => ({
		spans: row.spans.map((span: TextSpan): TextSpan => ({
			...span,
			onPress: (e: NeonEvent): void => {
				selected = problemOfRow(list, at);
				paint();
				openSelected();
			},
		})),
	});

	paint = (): void => {
		setNote(diagnosticsNote(list));
		const lineCount = columns();
		if (lineCount <= 0) { return; }
		const at = selected < 0 ? -1 : located(list, selected).row;
		top = scrolledTop(top, Math.max(0, at), DIAGNOSTICS_ROWS, rowCount(list));
		const rows = problemRows(list, props.shown, top, DIAGNOSTICS_ROWS, lineCount);
		while (lines.length() > rows.length) { lines.remove(lines.length() - 1); }
		for (let i = 0; i < rows.length; i++) {
			const row = pressable(rows[i], top + i);
			if (i < lines.length()) { lines.set(i, row); } else { lines.push(row); }
		}
		setPicked(at < 0 ? NO_BOX : {
			x: 0,
			y: (at - top) * props.rowHeight(),
			width: lineCount * props.cellWidth(),
			height: props.rowHeight(),
			color: SELECTION,
		});
	};

	const key = (e: NeonEvent): void => {
		match (e.key) {
			"Escape" => {
				setShowing(false);
				props.closed();
			}
			"Enter" => { openSelected(); }
			"ArrowDown" | "ArrowUp" => {
				selected = stepped(list, selected, e.key == "ArrowDown");
				paint();
			}
			_ => {}
		}
	};

	props.handle({
		show: (): void => {
			setShowing(true);
			listed();
			if (panel !== null) { (panel as ViewHandle).focus(); }
		},
		refresh: (): void => {
			if (showing()) { listed(); }
		},
	});

	return <Show when={showing()}>
		<View
			style={{ padding: PICKER_PADDING, backgroundColor: PANEL }}
			focusable
			ref={(handle: ViewHandle): void => {
				onSettled((): Cleanup | null => {
					panel = handle;
					handle.focus();
					return (): void => { panel = null; };
				});
			}}
			onKeyDown={key}
			onLayout={(e: NeonEvent): void => {
				const inner = e.width - 2 * PICKER_PADDING;
				if (inner == width) { return; }
				width = inner;
				paint();
			}}
		>
			<Text style={{ height: props.rowHeight(), marginBottom: PICKER_GAP, color: MUTED }} cellWidth={props.cellWidth()} spans={[{ text: note(), style: { color: MUTED } }]} />
			<View style={{ height: DIAGNOSTICS_ROWS * props.rowHeight(), overflow: "hidden" }}>
				<Overlay box={picked()} />
				{ForList<Row>({
					each: lines,
					children: (r: Accessor<Row>): NeonNode => <LineRow row={r()} cellWidth={props.cellWidth()} rowHeight={props.rowHeight()} />,
				})}
			</View>
		</View>
	</Show>;
}

when (testBuild) {
	function textOf(r: Row): string {
		let out = "";
		for (const s of r.spans) { out += s.text; }
		return out;
	}

	function problem(line: int32, character: int32, severity: Severity, message: string): Problem {
		return { line, character, endLine: line, endCharacter: character + 1, severity, message, source: "", unnecessary: false, raw: "" };
	}

	function listOf(): ProblemList {
		return problemList([
			{ uri: "b.ms", problems: [problem(2, 0, Severity.Warning, "unused")] },
			{ uri: "a.ms", problems: [problem(4, 18, Severity.Error, "bad type\nmore"), problem(0, 0, Severity.Warning, "w")] },
		], (uri: string): string => uri);
	}

	test "a problem row shows line:col, its severity, and the first line of its message" {
		const r = problemRow(problem(4, 18, Severity.Error, "bad type\nmore"), 30);
		assert textOf(r) == "  5:19 error bad type" + " ".repeat(9);
		const tone = r.spans.filter((s: TextSpan): boolean => s.text == "error");
		assert tone.length == 1 && (tone[0].style as Style).color == severityColor(Severity.Error);
		assert textOf(problemRow(problem(0, 0, Severity.Warning, "a long message here"), 16)) == "  1:1 warning a…";
	}

	test "rows group the problems under their file, and a scrolled top starts inside a file" {
		const all = problemRows(listOf(), (uri: string): string => uri, 0, 10, 14);
		assert all.length == 5 && textOf(all[0]).startsWith("a.ms  2") && textOf(all[1]).startsWith("  1:1 warning") && textOf(all[2]).startsWith("  5:19 error");
		assert textOf(all[3]).startsWith("b.ms  1");
		const tail = problemRows(listOf(), (uri: string): string => uri, 2, 2, 14);
		assert tail.length == 2 && textOf(tail[0]).startsWith("  5:19 error") && textOf(tail[1]).startsWith("b.ms");
	}

	test "the note counts errors and warnings" {
		assert diagnosticsNote(listOf()) == "1 error · 2 warnings";
		assert diagnosticsNote(problemList([], (uri: string): string => uri)) == "no problems";
	}
}
