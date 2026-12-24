import { NeonNode } from "../../../../../../neon/src/render/node";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Bias } from "../../../../model/core/document";
import { Selections, primaryRange } from "../../../../model/core/selection";
import { Outline, OutlineRow } from "../../../../model/assist/outline";
import { MenuMove } from "../../../../model/lists/menu";
import { Box } from "../../ui/overlay";
import { PICKER_ROWS, Picker, pickerBox } from "../../ui/picker";
import { tracked } from "../../ui/tracked";
import { ViewportState } from "../editor/viewportState";
import { Surface } from "../editor/surface";
import { symbolTone } from "../../../../view/kinds";
import { Look, useLook } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";
import { matchedSpans } from "../../content/rowSpans";

const MIN_COLUMNS: int32 = 30;
const MAX_COLUMNS: int32 = 70;
const INDENT = "  ";

function labelOf(outline: Outline, row: OutlineRow): string {
	const item = outline.item(row.index);
	return INDENT.repeat(item.depth) + item.name;
}

export function outlineColumns(outline: Outline): int32 {
	let widest = MIN_COLUMNS;
	for (const row of outline.rows()) { widest = Math.max(widest, cellsOf(labelOf(outline, row))); }
	return Math.min(MAX_COLUMNS, widest);
}

// A symbol indented by its depth in its kind's colour, the matched characters underlined.
export function outlineRow(look: Look, outline: Outline, k: int32, columns: int32): Row {
	const listed = outline.rows()[k];
	const item = outline.item(listed.index);
	const color = look.tone(symbolTone(item.kind));
	const base: Style = { color };
	const matched: Style = { color, textDecorationLine: "underline", textDecorationColor: color };
	const indent = INDENT.repeat(item.depth);
	const spans: TextSpan[] = [{ text: indent, style: base }];
	matchedSpans(clipped(item.name, columns - cellsOf(indent)), listed.positions, 0, base, matched, spans);
	return { spans };
}

// The picker over the editor's top as tall as the editor leaves room for.
export function pickerOver(surface: Surface, columns: int32, total: int32, padding: float64): Box {
	const f = surface.frame();
	const grid = surface.grid();
	const count = Math.max(1, Math.min(PICKER_ROWS, f.view.rows - 3));
	return pickerBox(columns, total, count, 0, surface.area().width, grid.cellWidth, grid.rowHeight, padding);
}

// The document's symbols to pick from. The editor shows the selected one while the picker is
// open, and goes back to where it was when the picker is cancelled.
export function OutlinePopup(props: {
	outline: Outline;
	seen: Accessor<int32>;
	selections: Accessor<Selections>;
	viewport: ViewportState;
	surface: Surface;
	confirmed: () => void;
	closed: () => void;
}): NeonNode {
	const { outline, viewport, surface } = props;
	const doc = surface.doc;
	const look = useLook();
	let back: (() => void) | null = null;
	let fromHead = -1;
	let fromVersion = 0;
	const shown = createMemo<boolean>((): boolean => tracked(props.seen, (): boolean => outline.shown()));
	createEffect<int32>(
		(prev: int32 | null): int32 => {
			props.seen();
			return props.selections().primaryRange().head;
		},
		(head: int32, prev: int32 | null): Cleanup | null => {
			if (!outline.shown()) {
				back = null;
				return null;
			}
			if (back === null) {
				back = viewport.wayBack();
				fromHead = head;
				fromVersion = doc.version();
			}
			if (head == doc.offsetSince(fromVersion, fromHead, Bias.Right)) { (back as () => void)(); }
			else { viewport.center(doc.lineOf(head)); }
			return null;
		},
	);
	return <Picker
		placeholder="symbol"
		shown={shown()}
		box={tracked(props.seen, (): Box => pickerOver(surface, outlineColumns(outline), outline.rows().length as int32, look.padding))}
		count={tracked(props.seen, (): int32 => outline.rows().length as int32)}
		selected={tracked(props.seen, (): int32 => outline.selected)}
		row={(k: int32, columns: int32): Row => {
			props.seen();
			return outlineRow(look, outline, k, columns);
		}}
		onQuery={(text: string): void => { outline.search(text); }}
		onMove={(m: MenuMove): void => { outline.move(m); }}
		onConfirm={(): void => {
			outline.confirm();
			props.confirmed();
		}}
		onCancel={(): void => {
			if (back !== null) { (back as () => void)(); }
			outline.dismiss();
			props.closed();
		}}
	/>;
}

when (testBuild) {
	import { single } from "../../../../model/core/selection";
	import { Editor } from "../../../../model/core/editor";
	import { Document } from "../../../../model/core/document";
	import { OutlineItem, SymbolProvider } from "../../../../model/assist/outline";
	import { Tone } from "../../../../view/tone";
	import { DEFAULT_LOOK, colorOf } from "../../../theme";
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Folds } from "../../../../model/navigation/folds";
	import { InlayHints } from "../../../../model/assist/inlays";
	import { inlayProvider, timers } from "../../../../lsp/providers";
	import { Grid } from "../../ui/grid";
	import { TEST_GRID, mounted, textsIn } from "../../ui/testing";
	import { createVersion } from "../../ui/tracked";
	import { Area } from "../editor/surface";
	import { EditorTicks, createEditorTicks } from "../editor/editorTicks";
	import { createViewport } from "../editor/viewportState";

	test "rows indent by depth, take the kind's colour and underline the matched characters" {
		let answer: (found: OutlineItem[] | null) => void = (found: OutlineItem[] | null): void => {};
		const provider: SymbolProvider = {
			ask: (done: (found: OutlineItem[] | null) => void): int32 => {
				answer = done;
				return 1;
			},
			cancel: (id: int32): void => {},
		};
		const outline = new Outline(new Editor(new Document("class Shape { draw() {} }")), provider, (m: string): void => {}, (): void => {});
		outline.open();
		answer([{ name: "Shape", kind: 5, depth: 0, from: 0, to: 25 }, { name: "draw", kind: 6, depth: 1, from: 14, to: 23 }]);
		outline.search("dw");
		assert outlineColumns(outline) == MIN_COLUMNS;
		const rows = [outlineRow(DEFAULT_LOOK, outline, 0, 30), outlineRow(DEFAULT_LOOK, outline, 1, 30)];
		assert rows[0].spans[1].text == "Shape" && rows[0].spans[1].style.color == colorOf(Tone.Type);
		const draw = rows[1].spans;
		assert draw[0].text == "  " && draw[1].text == "d" && draw[1].style.textDecorationLine == "underline";
		assert draw[2].text == "ra" && draw[3].text == "w" && draw[3].style.color == colorOf(Tone.Function);
	}

	test "the outline previews the selected symbol and goes back to where it was on the symbol the cursor was on" {
		const lines: string[] = [];
		for (let i = 0; i < 60; i++) { lines.push(i == 50 ? "function late() {}" : `// ${i}`); }
		const editor = new Editor(new Document(lines.join("
")));
		let answer: (found: OutlineItem[] | null) => void = (found: OutlineItem[] | null): void => {};
		const [seen, changed] = createVersion();
		const outline = new Outline(editor, {
			ask: (done: (found: OutlineItem[] | null) => void): int32 => {
				answer = done;
				return 1;
			},
			cancel: (id: int32): void => {},
		}, (m: string): void => {}, changed);
		const folds = new Folds(null);
		const hints = new InlayHints(editor.doc, inlayProvider(null, timers()), (m: string): void => {}, (): void => {});
		const ticks = createRoot<EditorTicks>((d: () => void): EditorTicks => createEditorTicks(editor, folds));
		const viewport = createRoot<ViewportState>((d: () => void): ViewportState =>
			createViewport(editor, folds, hints, accessor((): int32 => 0), ticks));
		viewport.resize({ columns: 60, rows: 10 });
		const surface: Surface = {
			doc: editor.doc,
			frame: viewport.frame,
			grid: accessor((): Grid => TEST_GRID),
			area: accessor((): Area => ({ width: 600, height: 200 })),
		};
		let closed = 0;
		const root = mounted(<OutlinePopup
			outline={outline}
			seen={seen()}
			selections={ticks.selections()}
			viewport={viewport}
			surface={surface}
			confirmed={(): void => {}}
			closed={(): void => { closed += 1; }}
		/>);
		outline.open();
		const start = editor.doc.lineStart(50);
		answer([{ name: "early", kind: 12, depth: 0, from: 0, to: 4 }, { name: "late", kind: 12, depth: 0, from: start, to: start + 18 }]);
		flush();
		assert textsIn(root).includes("late") && viewport.now().line == 0;
		outline.move(MenuMove.Next);
		flush();
		assert viewport.now().line == 45;
		outline.move(MenuMove.Previous);
		flush();
		assert viewport.now().line == 0;
		outline.close();
		flush();
		editor.select(single(editor.doc.lineStart(20)));
		viewport.scroll(18);
		outline.open();
		const twentieth = editor.doc.lineStart(20);
		answer([{ name: "early", kind: 12, depth: 0, from: twentieth, to: twentieth + 4 }, { name: "late", kind: 12, depth: 0, from: start, to: start + 18 }]);
		flush();
		assert viewport.now().line == 18;
		new Editor(editor.doc).replaceSelections("new\nnew\n");
		flush();
		assert viewport.now().line == 20;
		outline.move(MenuMove.Next);
		flush();
		assert viewport.now().line == 47;
		outline.move(MenuMove.Previous);
		flush();
		assert viewport.now().line == 20;
	}
}
