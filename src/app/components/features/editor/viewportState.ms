import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect } from "../../../../../../neon/src/core/effect";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Bias } from "../../../../model/core/document";
import { Editor } from "../../../../model/core/editor";
import { primaryRange } from "../../../../model/core/selection";
import { Inlay, InlayHints } from "../../../../model/assist/inlays";
import { Folds } from "../../../../model/navigation/folds";
import { Fold, shownEnd, shownLine } from "../../../../model/navigation/foldQueries";
import { Viewport, centered, revealed, revealedCells, resized, scrolledBy, nudged, shifted, slid, wheeled } from "../../../../view/viewport";
import { VisualRow, cellIn, rowIndexOf, rowsOf } from "../../../../view/wrap";
import { Frame, firstOffset, framed, gutterWidth, lastOffset, originAfter, widest } from "../../../../view/frame";
import { Cover, Fit } from "../../../../view/pointer";
import { createHeld } from "../../ui/tracked";
import { EditorTicks } from "./editorTicks";

// Where the editor looks: the scroll position over the text, its size in cells, and wrapping.
// Handlers move it and read it back through `now`; the frame it shows is derived.
export interface ViewportState {
	view: Accessor<Viewport>;
	frame: Accessor<Frame>;
	wrap: Accessor<boolean>;
	columns: Accessor<int32>;
	now: () => Viewport;
	wayBack: () => () => void;
	frameNow: () => Frame;
	wrapWidth: () => int32;
	sized: () => boolean;
	resize: (fit: Fit) => void;
	cover: (cover: Cover) => void;
	set: (next: Viewport) => void;
	toggleWrap: () => void;
	scroll: (rows: int32) => void;
	nudge: (rows: float64) => void;
	wheel: (notches: float64) => boolean;
	slide: (notches: float64) => boolean;
	pan: (rows: float64, cols: float64) => boolean;
	center: (line: int32) => void;
	reveal: () => void;
	revealSelection: () => void;
	revealDragged: () => void;
}

const TOP: Viewport = { line: 0, sub: 0, left: 0, rows: 0, cols: 0, pending: 0, pendingCols: 0 };

function sameView(a: Viewport, b: Viewport): boolean {
	return a.line == b.line && a.sub == b.sub && a.left == b.left && a.rows == b.rows && a.cols == b.cols &&
		a.pending == b.pending && a.pendingCols == b.pendingCols &&
		a.coveredRows == b.coveredRows && a.coveredFrom == b.coveredFrom;
}

export function createViewport(editor: Editor, folds: Folds, hints: InlayHints, hintsSeen: Accessor<int32>, ticks: EditorTicks): ViewportState {
	const doc = editor.doc;
	let top = doc.anchor(0, Bias.Left);
	onCleanup((): void => { doc.release(top); });
	const pos = createHeld<Viewport>(TOP, (a: Viewport, b: Viewport): boolean => false);
	const size = createHeld<Fit>({ columns: 0, rows: 0 }, (a: Fit, b: Fit): boolean => a.columns == b.columns && a.rows == b.rows);
	const cover = createHeld<Cover>({ rows: 0, column: 0 }, (a: Cover, b: Cover): boolean => a.rows == b.rows && a.column == b.column);
	const wrap = createHeld<boolean>(false);
	let centerOnSize = -1;
	const shown = (): Fold[] => folds.shown(doc);
	const cols = (): int32 => Math.max(1, size.now().columns - gutterWidth(doc.lineCount()));
	const wrapWidth = (): int32 => wrap.now() ? cols() : 0;
	const lineHints = (line: int32): Inlay[] => {
		const fs = shown();
		const first = doc.shownLine(fs, line);
		return hints.within(doc.lineStart(first), doc.shownEnd(fs, first));
	};
	const lineRows = (line: int32): Vec<VisualRow> => rowsOf(doc, line, wrapWidth(), wrap.now() ? lineHints(line) : [], shown());
	const rowsIn = (line: int32): int32 => lineRows(line).length as int32;
	const spanOf = (line: int32): [int32, int32] => {
		const fs = shown();
		if (fs.length == 0) { return [line, line]; }
		const first = doc.shownLine(fs, line);
		return [first, doc.lineOf(doc.shownEnd(fs, first))];
	};
	const normal = (v: Viewport): Viewport => {
		const { rows, column } = cover.now();
		const covered: Viewport = { ...v, coveredRows: rows, coveredFrom: column - gutterWidth(doc.lineCount()) };
		return covered.resized(size.now().rows, cols(), doc.lineCount(), rowsIn, spanOf);
	};
	const now = (): Viewport => normal({ ...pos.now(), line: doc.lineOf(doc.resolve(top)) });
	const dragged = (): Viewport => {
		const v = now();
		return { ...v, coveredRows: Math.max(0, -v.sub) };
	};
	const set = (next: Viewport): void => {
		const v = normal(next);
		doc.release(top);
		top = doc.anchor(doc.lineStart(v.line), Bias.Left);
		pos.set(v);
	};
	const frameOf = (v: Viewport, prev: Frame | null): Frame => {
		const fs = shown();
		const rows = size.now().rows > 0 ? framed(doc, v, wrapWidth(), lineHints, fs) : [];
		const inlays = rows.length == 0 ? [] : hints.within(rows[0].from, rows[rows.length - 1].to);
		return { view: v, rows, inlays, folds: fs, origin: originAfter(prev, rows) };
	};
	const view = createMemo<Viewport>((): Viewport => {
		ticks.version();
		ticks.folds();
		hintsSeen();
		wrap.value();
		size.value();
		cover.value();
		pos.value();
		return now();
	}, { equals: sameView });
	const frame = createMemo<Frame>((prev: Frame | null): Frame => {
		const v = view();
		ticks.version();
		ticks.folds();
		hintsSeen();
		wrap.value();
		return frameOf(v, prev);
	});
	createEffect<Frame>(
		(prev: Frame | null): Frame => frame(),
		(f: Frame, prev: Frame | null): Cleanup | null => {
			if (f.rows.length > 0) { hints.visible(f.firstOffset(), f.lastOffset()); }
			return null;
		},
	);
	const center = (line: int32): void => {
		if (size.now().rows <= 1) {
			centerOnSize = line;
			return;
		}
		set(now().centered(line, doc.lineCount(), rowsIn, spanOf));
	};
	const revealing = (v: Viewport, whole: boolean = false): Viewport => {
		const { anchor, head } = editor.selections.primaryRange();
		const line = doc.shownLine(shown(), doc.lineOf(head));
		const rows = lineRows(line);
		const k = rowIndexOf(rows, head);
		const cellOf = (offset: int32): int32 => cellIn(doc, rows[k], offset, lineHints(line), shown());
		const cell = cellOf(head);
		const tail = whole && doc.shownLine(shown(), doc.lineOf(anchor)) == line ? anchor : head;
		const across = wrap.now() ? v : v.revealedCells(cellOf(tail), cell);
		return across.revealed(line, k, doc.lineCount(), rowsIn, spanOf, cell);
	};
	return {
		view,
		frame,
		wrap: wrap.value,
		columns: createMemo<int32>((): int32 => size.value().columns),
		now,
		wayBack: (): (() => void) => {
			const was = now();
			const from = doc.lineStart(was.line);
			const version = doc.version();
			return (): void => {
				const at = doc.offsetSince(version, from, Bias.Left);
				set(at === null ? was : { ...was, line: doc.lineOf(at as int32) });
			};
		},
		frameNow: (): Frame => frameOf(now(), null),
		wrapWidth,
		sized: (): boolean => size.now().rows > 0,
		resize: (fit: Fit): void => {
			size.set(fit);
			if (centerOnSize >= 0 && fit.rows > 1) {
				const line = centerOnSize;
				centerOnSize = -1;
				center(line);
			}
		},
		cover: (next: Cover): void => {
			const was = now();
			const caretInSight = sameView(revealing(was), was);
			cover.set(next);
			if (caretInSight) { set(revealing(now())); }
		},
		set,
		toggleWrap: (): void => {
			wrap.set(!wrap.now());
			set({ ...now(), sub: 0, left: 0 });
		},
		scroll: (rows: int32): void => { set(now().scrolledBy(rows, doc.lineCount(), rowsIn, spanOf)); },
		nudge: (rows: float64): void => { set(dragged().nudged(rows, doc.lineCount(), rowsIn, spanOf)); },
		wheel: (notches: float64): boolean => {
			const was = now();
			const next = was.wheeled(notches, doc.lineCount(), rowsIn, spanOf);
			set(next);
			return next.line != was.line || next.sub != was.sub;
		},
		slide: (notches: float64): boolean => {
			const was = now();
			if (wrap.now()) { return false; }
			const next = was.slid(notches, frameOf(was, null).widest(doc));
			set(next);
			return next.left != was.left;
		},
		pan: (rows: float64, cols: float64): boolean => {
			const was = now();
			const down = was.nudged(rows, doc.lineCount(), rowsIn, spanOf);
			const next = wrap.now() || cols == 0 ? down : down.shifted(cols, frameOf(was, null).widest(doc));
			set(next);
			return next.line != was.line || next.sub != was.sub || next.left != was.left;
		},
		center,
		reveal: (): void => {
			const _opened = folds.reveal(editor);
			set(revealing(now()));
		},
		revealSelection: (): void => {
			const _opened = folds.reveal(editor);
			set(revealing(now(), true));
		},
		revealDragged: (): void => {
			const _opened = folds.reveal(editor);
			set(revealing(dragged()));
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { Document } from "../../../../model/core/document";
	import { single, span } from "../../../../model/core/selection";
	import { reloaded } from "../../../../model/editing/reload";
	import { inlayProvider, timers } from "../../../../lsp/providers";
	import { createEditorTicks } from "./editorTicks";

	function lines(n: int32): string {
		let text = "";
		for (let i = 0; i < n; i++) { text += `line ${i}
`; }
		return text;
	}

	function viewportOf(editor: Editor): ViewportState {
		const folds = new Folds(null);
		const hints = new InlayHints(editor.doc, inlayProvider(null, timers()), (message: string): void => {}, (): void => {});
		return createRoot<ViewportState>((d: () => void): ViewportState =>
			createViewport(editor, folds, hints, accessor((): int32 => 0), createEditorTicks(editor, folds)));
	}

	test "a scroll moves the frame and numbers its rows on from where they were" {
		const v = viewportOf(new Editor(new Document(lines(100))));
		v.resize({ columns: 40, rows: 10 });
		flush();
		assert v.frame().rows.length == 10 && v.frame().origin == 0 && v.view().cols == 34;
		v.scroll(1);
		assert v.now().line == 1;
		flush();
		assert v.frame().rows[0].line == 1 && v.frame().origin == 1;
		v.scroll(-1);
		flush();
		assert v.frame().origin == 0;
	}

	test "a pan keeps the fraction of a row and of a column it did not reach, and has no columns to move when wrapped" {
		const v = viewportOf(new Editor(new Document(`${"x".repeat(100)}\n`.repeat(100))));
		v.resize({ columns: 40, rows: 10 });
		assert !v.pan(0, 0.6) && v.pan(0, 0.6) && v.now().left == 1;
		assert !v.pan(0.6, 0) && v.pan(0.6, 0) && v.now().line == 1;
		v.toggleWrap();
		assert !v.pan(0, 3) && v.now().left == 0;
	}

	test "a center asked before the size is known lands once it is" {
		const editor = new Editor(new Document(lines(100)));
		const v = viewportOf(editor);
		v.center(50);
		v.resize({ columns: 40, rows: 10 });
		assert v.now().line == 45;
		editor.select(single(editor.doc.lineStart(80)));
		v.reveal();
		flush();
		assert v.view().line == 71 && v.frame().rows[9].line == 80;
	}

	test "a selection is revealed whole on its line, and by its caret when it spans lines, is extended or dragged, or lines wrap" {
		const editor = new Editor(new Document(`${"x".repeat(200)}\nab`));
		const v = viewportOf(editor);
		v.resize({ columns: 40, rows: 10 });
		let wrapped = false;
		const leftAfter = (anchor: int32, head: int32, reveal: () => void): int32 => {
			v.set({ ...v.now(), left: wrapped ? 0 : 100 });
			editor.select({ ranges: [span(anchor, head)], primary: 0 });
			reveal();
			return v.now().left;
		};
		assert leftAfter(10, 20, v.revealSelection) == 10;
		assert leftAfter(10, 20, v.reveal) == 20 && leftAfter(10, 20, v.revealDragged) == 20;
		assert leftAfter(5, 202, v.revealSelection) == 1;
		v.toggleWrap();
		wrapped = true;
		assert leftAfter(100, 110, v.revealSelection) == 0;
	}

	test "a bar over the text brings the caret clear of it as it opens and grows, not back to a view scrolled away, and leaves no blank row when it closes" {
		const editor = new Editor(new Document(`${"x".repeat(60)}\n`.repeat(100)));
		const v = viewportOf(editor);
		v.resize({ columns: 80, rows: 10 });
		const caretRow = (): int32 => v.frameNow().rowHolding(editor.selections.primaryRange().head);
		editor.select(single(20));
		v.cover({ rows: 3, column: 40 });
		assert caretRow() == 0;
		editor.select(single(50));
		v.reveal();
		assert caretRow() == 3 && v.now().sub == -3;
		v.cover({ rows: 5, column: 40 });
		assert caretRow() == 5;
		v.cover({ rows: 0, column: 0 });
		flush();
		assert caretRow() == 0 && v.frame().rows[0].cell == 0;
		v.scroll(30);
		v.cover({ rows: 3, column: 40 });
		assert v.now().line == 30;
		v.reveal();
		assert caretRow() == 3;
	}

	test "the top row stays on its text through edits above it, whichever editor makes or undoes them, and a scroll goes on from there" {
		const editor = new Editor(new Document(lines(100)));
		const other = new Editor(editor.doc);
		const v = viewportOf(editor);
		v.resize({ columns: 40, rows: 10 });
		v.scroll(30);
		flush();
		const top = (): string => {
			flush();
			return `${v.view().line} ${editor.doc.line(v.frame().rows[0].line)}`;
		};
		assert top() == "30 line 30";
		other.replaceSelections("new\nnew\n");
		assert v.now().line == 32 && top() == "32 line 30";
		v.scroll(-2);
		assert top() == "30 line 28";
		assert editor.undo() && top() == "28 line 28";
		editor.select(single(0));
		editor.replaceSelections("new\n");
		assert top() == "29 line 28";
		editor.select(single(editor.doc.lineEnd(29)));
		editor.replaceSelections("\nbelow");
		assert top() == "29 line 28";
		editor.select(single(editor.doc.lineStart(29)));
		editor.replaceSelections("at its start\n");
		assert top() == "29 at its start";
		reloaded(other, "short\n");
		assert top() == "0 short";
	}
}
