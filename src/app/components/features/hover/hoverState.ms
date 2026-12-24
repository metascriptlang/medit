import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { TextRange } from "../../../../model/core/document";
import { Diagnostic } from "../../../../model/assist/diagnostics";
import { Session } from "../../../../lsp/session";
import { Waits } from "../../../../lsp/providers";
import { gutterWidth } from "../../../../view/frame";
import { useLook } from "../../../theme";
import { Highlight, cardOf } from "../../content/card";
import { createHeld } from "../../ui/tracked";
import { createWaits } from "../../ui/timers";
import { Anchor, Surface, anchorOf } from "../editor/surface";
import { CardAt, placed } from "./hoverCard";

const HOVER_DELAY_MS: int32 = 300;

struct Hovered {
	anchor: int32;
	diagnostics: Diagnostic[];
	markdown: string;
}

// The card over the text under the pointer: the diagnostics there at once, then what the server
// says once the pointer rests. It stays while the pointer is over the range it describes.
export interface Hover {
	at: Accessor<CardAt | null>;
	over: (offset: int32) => void;
	ask: (offset: int32) => void;
	show: (d: Diagnostic) => void;
	hide: () => void;
}

export function createHover(session: Session | null, surface: Surface, highlight: Highlight, base: Waits | null = null): Hover {
	const doc = surface.doc;
	const look = useLook();
	const waits = base === null ? createWaits() : createWaits(base as Waits);
	const shown = createHeld<Hovered | null>(null);
	let range: TextRange | null = null;
	let point = -1;
	let timer = -1;
	let asked = -1;
	let seq = 0;
	const stop = (): void => {
		if (timer >= 0) { waits.stopWaiting(timer); }
		timer = -1;
		if (session !== null && asked >= 0) { (session as Session).cancel(asked); }
		asked = -1;
		seq += 1;
	};
	onCleanup(stop);
	const hide = (): void => {
		stop();
		point = -1;
		range = null;
		shown.set(null);
	};
	const ask = (offset: int32): void => {
		const diagnostics = session === null ? [] : (session as Session).diagnostics.at(doc, offset);
		point = offset;
		if (diagnostics.length > 0) {
			range = { from: diagnostics[0].from, to: diagnostics[0].to };
			shown.set({ anchor: offset, diagnostics, markdown: "" });
		}
		if (session === null) { return; }
		const mine = seq;
		asked = (session as Session).hover(offset, (text: string, over: TextRange | null): void => {
			if (mine != seq) { return; }
			asked = -1;
			if (over !== null) { range = over; }
			shown.set({ anchor: over === null ? offset : (over as TextRange).from, diagnostics, markdown: text });
		});
	};
	return {
		at: createMemo<CardAt | null>((): CardAt | null => {
			const h = shown.value();
			const f = surface.frame();
			const grid = surface.grid();
			const area = surface.area();
			if (h === null) { return null; }
			const hovered = h as Hovered;
			const card = cardOf(look, hovered.diagnostics, hovered.markdown, f.view.cols + gutterWidth(doc.lineCount()), highlight);
			const at = anchorOf(doc, f, grid, hovered.anchor);
			if (card.rows.length == 0 || at === null) { return null; }
			const a = at as Anchor;
			return { card, box: placed(card, a.x, a.row * grid.rowHeight, grid.rowHeight, grid.cellWidth, area.width) };
		}),
		over: (offset: int32): void => {
			if (range !== null && offset >= (range as TextRange).from && offset < (range as TextRange).to) { return; }
			if (offset >= 0 && offset == point) { return; }
			hide();
			if (offset < 0) { return; }
			point = offset;
			timer = waits.wait(HOVER_DELAY_MS, (): void => {
				timer = -1;
				ask(offset);
			});
		},
		ask,
		show: (d: Diagnostic): void => {
			stop();
			range = { from: d.from, to: d.to };
			point = d.from;
			shown.set({ anchor: d.from, diagnostics: [d], markdown: "" });
		},
		hide,
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Document } from "../../../../model/core/document";
	import { Severity } from "../../../../model/assist/diagnostics";
	import { Inlay } from "../../../../model/assist/inlays";
	import { Frame, framed } from "../../../../view/frame";
	import { Viewport } from "../../../../view/viewport";
	import { Tone } from "../../../../view/tone";
	import { Grid } from "../../ui/grid";
	import { Area } from "../editor/surface";

	test "a diagnostic's card shows at its start and stays while the pointer is over its range" {
		const doc = new Document("a\nlet x = 1;\n");
		const view: Viewport = { line: 0, sub: 0, left: 0, rows: 10, cols: 74, pending: 0 };
		const f: Frame = { view, rows: framed(doc, view, 0, (line: int32): Inlay[] => []), inlays: [], folds: [], origin: 0 };
		const surface: Surface = {
			doc,
			frame: accessor((): Frame => f),
			grid: accessor((): Grid => ({ cellWidth: 10, rowHeight: 20 })),
			area: accessor((): Area => ({ width: 800, height: 400 })),
		};
		const waited: (() => void)[] = [];
		const stopped: int32[] = [];
		const fake: Waits = {
			wait: (ms: int32, run: () => void): int32 => {
				waited.push(run);
				return waited.length as int32;
			},
			stopWaiting: (timer: int32): void => { stopped.push(timer); },
		};
		let dispose: () => void = (): void => {};
		const hover = createRoot<Hover>((d: () => void): Hover => {
			dispose = d;
			return createHover(null, surface, (s: string, l: string): Tone[] | null => null, fake);
		});
		hover.show({ from: 6, to: 7, severity: Severity.Error, message: "unused", source: "", unnecessary: false, raw: "" });
		flush();
		assert hover.at() !== null && (hover.at() as CardAt).box.y >= 40;
		hover.over(6);
		flush();
		assert hover.at() !== null && waited.length == 0;
		hover.over(2);
		flush();
		assert hover.at() === null && waited.length == 1;
		dispose();
		assert stopped.length == 1 && stopped[0] == 1;
	}
}
