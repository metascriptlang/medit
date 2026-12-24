import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { ForUnkeyed } from "../../../../../../neon/src/macros/ui/flow";
import { BracketPair, enclosingBrackets } from "../../../../model/editing/brackets";
import { Sel, isEmpty, primaryRange, span } from "../../../../model/core/selection";
import { Occurrences } from "../../../../model/assist/occurrences";
import { Query, shownMatches } from "../../../../model/navigation/find";
import {
	Carets,
	Shade,
	Spot,
	Stripe,
	caretsOf,
	firstOffset,
	foldStripes,
	gutterWidth,
	lastOffset,
	lineStripes,
	occurrenceStripes,
	rangesStriped,
	selectionStripes,
} from "../../../../view/frame";
import { Waits } from "../../../../lsp/providers";
import { Look, useLook } from "../../../theme";
import { Box, Overlay } from "../../ui/overlay";
import { createBlink } from "./blink";
import { EditorTicks } from "./editorTicks";
import { ShadeBox, caretBox, stripeBox } from "./paint";
import { Surface } from "./surface";

const NO_SELS: Sel[] = [];

function sameBox(p: Box, q: Box): boolean {
	return p.x == q.x && p.y == q.y && p.width == q.width && p.height == q.height;
}

function sameBoxes(a: Box[], b: Box[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (!sameBox(a[i], b[i])) { return false; }
	}
	return true;
}

function sameShades(a: ShadeBox[], b: ShadeBox[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (!sameBox(a[i].box, b[i].box) || a[i].color != b[i].color) { return false; }
	}
	return true;
}

function textX(surface: Surface): float64 {
	return gutterWidth(surface.doc.lineCount()) * surface.grid().cellWidth;
}

function boxesOf(look: Look, surface: Surface, stripes: () => Stripe[]): Accessor<ShadeBox[]> {
	return createMemo<ShadeBox[]>((): ShadeBox[] => {
		const grid = surface.grid();
		const x = textX(surface);
		return stripes().map((s: Stripe): ShadeBox => stripeBox(look, s, x, grid.cellWidth, grid.rowHeight));
	}, { equals: sameShades });
}

function Boxes(props: { boxes: Accessor<ShadeBox[]> }): NeonNode {
	return ForUnkeyed<ShadeBox>({ each: props.boxes, children: (b: Accessor<ShadeBox>, index: number): NeonNode => <Overlay box={b().box} color={b().color} /> });
}

// The brackets around an empty selection's caret.
export function createBrackets(ticks: EditorTicks, surface: Surface): Accessor<Sel[]> {
	const doc = surface.doc;
	return createMemo<Sel[]>((): Sel[] => {
		ticks.version();
		const s = ticks.selections().primaryRange();
		if (!s.isEmpty()) { return NO_SELS; }
		const found = doc.enclosingBrackets(s.head, s.head);
		if (found === null) { return NO_SELS; }
		const p = found as BracketPair;
		return [span(p.open, p.open + 1), span(p.close, p.close + 1)];
	});
}

// The shades under the text, a layer per kind drawn in this order: the cursor's line, folds,
// occurrences of the symbol under the cursor, find matches, the brackets around the cursor and
// the selections. Each layer is written only when its own boxes change.
export function TextShades(props: {
	surface: Surface;
	ticks: EditorTicks;
	occurrences: Occurrences;
	occurrencesSeen: Accessor<int32>;
	matching: Accessor<Query | null>;
}): NeonNode {
	const { surface, ticks, occurrences } = props;
	const doc = surface.doc;
	const look = useLook();
	const brackets = createBrackets(ticks, surface);
	const lines = boxesOf(look, surface, (): Stripe[] => lineStripes(surface.frame(), ticks.selections()));
	const folds = boxesOf(look, surface, (): Stripe[] => foldStripes(doc, surface.frame()));
	const found = boxesOf(look, surface, (): Stripe[] => {
		props.occurrencesSeen();
		const f = surface.frame();
		return f.rows.length == 0 ? [] : occurrenceStripes(doc, f, occurrences.within(f.firstOffset(), f.lastOffset()));
	});
	const matches = boxesOf(look, surface, (): Stripe[] => {
		const q = props.matching();
		const f = surface.frame();
		if (q === null || f.rows.length == 0) { return []; }
		return rangesStriped(doc, f, doc.shownMatches(q as Query, f.firstOffset(), f.lastOffset(), f.folds), Shade.Match);
	});
	const bracketed = boxesOf(look, surface, (): Stripe[] => rangesStriped(doc, surface.frame(), brackets(), Shade.Bracket));
	const selected = boxesOf(look, surface, (): Stripe[] => selectionStripes(doc, surface.frame(), ticks.selections()));
	return <>
		<Boxes boxes={lines} />
		<Boxes boxes={folds} />
		<Boxes boxes={found} />
		<Boxes boxes={matches} />
		<Boxes boxes={bracketed} />
		<Boxes boxes={selected} />
	</>;
}

export interface CaretBoxes {
	shown: Accessor<Box[]>;
	primary: Accessor<Box | null>;
}

// A caret at each selection's head in the frame, and the primary one's box, which input methods
// place their window by.
export function createCaretBoxes(surface: Surface, ticks: EditorTicks): CaretBoxes {
	const doc = surface.doc;
	const carets = createMemo<Carets>((): Carets => caretsOf(doc, surface.frame(), ticks.selections()));
	const box = (s: Spot): Box => caretBox(s, textX(surface), surface.grid().cellWidth, surface.grid().rowHeight);
	return {
		shown: createMemo<Box[]>((): Box[] => carets().shown.map(box), { equals: sameBoxes }),
		primary: createMemo<Box | null>((): Box | null => {
			const p = carets().primary;
			return p === null ? null : box(p as Spot);
		}, { equals: (a: Box | null, b: Box | null): boolean => a === null || b === null ? a === b : sameBox(a as Box, b as Box) }),
	};
}

// The carets, shown at once wherever they move, and steady while not `blinking`.
export function CaretLayer(props: { boxes: Accessor<Box[]>; blinking: Accessor<boolean>; waits?: Waits | null }): NeonNode {
	const blink = createBlink(props.waits);
	const look = useLook();
	createEffect<boolean>(
		(prev: boolean | null): boolean => {
			props.boxes();
			return props.blinking();
		},
		(on: boolean, prev: boolean | null): Cleanup | null => {
			if (on) { blink.restart(); } else { blink.hold(); }
			return null;
		},
	);
	return ForUnkeyed<Box>({ each: props.boxes, children: (b: Accessor<Box>, index: number): NeonNode => <Overlay box={b()} color={look.caret} shown={blink.on()} /> });
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { View } from "../../../../../../neon/src/components/primitives";
	import { Editor } from "../../../../model/core/editor";
	import { Document } from "../../../../model/core/document";
	import { single } from "../../../../model/core/selection";
	import { Folds } from "../../../../model/navigation/folds";
	import { InlayHints } from "../../../../model/assist/inlays";
	import { inlayProvider, occurrenceProvider, timers } from "../../../../lsp/providers";
	import { Grid } from "../../ui/grid";
	import { HostWrites, mountedOn, writeCountingHost } from "../../ui/testing";
	import { createVersion } from "../../ui/tracked";
	import { createEditorTicks } from "./editorTicks";
	import { ViewportState, createViewport } from "./viewportState";
	import { Area } from "./surface";

	const NO_QUERY: Query | null = null;

	class FakeWaits {
		runs: (() => void)[] = [];
		stopped: int32 = 0;
	}

	test "a caret move rewrites its line's shade and its caret, brackets around it are shaded, and a blink writes only the caret's opacity" {
		const editor = new Editor(new Document("f(a, b)
line two
line three
"));
		const folds = new Folds(null);
		const fake = new FakeWaits();
		const waits: Waits = {
			wait: (ms: int32, run: () => void): int32 => {
				fake.runs.push(run);
				return fake.runs.length as int32;
			},
			stopWaiting: (id: int32): void => { fake.stopped += 1; },
		};
		const [ticks, surface, carets, viewport] = createRoot<[EditorTicks, Surface, CaretBoxes, ViewportState]>((d: () => void): [EditorTicks, Surface, CaretBoxes, ViewportState] => {
			const t = createEditorTicks(editor, folds);
			const hints = new InlayHints(editor.doc, inlayProvider(null, timers()), (m: string): void => {}, (): void => {});
			const v = createViewport(editor, folds, hints, accessor((): int32 => 0), t);
			const s: Surface = {
				doc: editor.doc,
				frame: v.frame,
				grid: accessor((): Grid => ({ cellWidth: 10, rowHeight: 20 })),
				area: accessor((): Area => ({ width: 400, height: 200 })),
			};
			return [t, s, createCaretBoxes(s, t), v];
		});
		viewport.resize({ columns: 40, rows: 10 });
		flush();
		const [seen, changed] = createVersion();
		const occurrences = new Occurrences(editor, occurrenceProvider(null, timers()), changed);
		const writes = new HostWrites();
		const root = mountedOn(writeCountingHost(writes), <View>
			<TextShades surface={surface} ticks={ticks} occurrences={occurrences} occurrencesSeen={seen()} matching={NO_QUERY} />
			<CaretLayer boxes={carets.shown()} blinking={true} waits={waits} />
		</View>);
		flush();
		const mounted = writes.total();
		editor.select(single(10));
		flush();
		const moved = writes.total() - mounted;
		const nodes = writes.nodes;
		editor.select(single(2));
		flush();
		const before = writes.total();
		fake.runs[fake.runs.length - 1]();
		flush();
		const blinked = writes.total() - before;
		assert moved == 2 && blinked == 1;
		assert writes.nodes > nodes && fake.stopped == 2;
		assert (carets.primary() as Box).x == (gutterWidth(3) + 2) * 10;
	}
}
