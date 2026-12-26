import { DOM_DELTA_PIXEL, NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { Editor } from "../../../../model/core/editor";
import { Folds, Toggle } from "../../../../model/navigation/folds";
import { Palette } from "../../../../model/workspace/palette";
import { Gesture, drag, press } from "../../../../commands/index";
import { dragScrollRows } from "../../../../view/viewport";
import {
	FoldHit,
	FoldPress,
	clicksAfter,
	foldPressAt,
	offsetAt,
	offsetUnder,
	overGutter,
	sideways,
} from "../../../../view/pointer";
import { Box } from "../../ui/overlay";
import { POPUP_BORDER } from "../../ui/popup";
import { createHeld } from "../../ui/tracked";
import { MenuShown } from "../completion/completionPopup";
import { CardAt } from "../hover/hoverCard";
import { Hover } from "../hover/hoverState";
import { ListShown, entryAt } from "../references/listPopup";
import { Assists } from "./assists";
import { Surface } from "./surface";
import { ViewportState } from "./viewportState";

const MULTI_CLICK_MS: float64 = 400;
const PRIMARY_BUTTON: int32 = 1;

// What the pointer over the text acts on, and the popups over the text it can land on.
export interface PointerParts {
	editor: Editor;
	folds: Folds;
	viewport: ViewportState;
	surface: Surface;
	assists: Assists;
	palette: Palette;
	hover: Hover;
	menu: Accessor<MenuShown | null>;
	list: Accessor<ListShown | null>;
	run: (name: string) => void;
}

export interface EditorPointer {
	overGutter: Accessor<boolean>;
	pressed: (e: NeonEvent) => void;
	moved: (e: NeonEvent) => void;
	released: (e: NeonEvent) => void;
	wheeled: (e: NeonEvent) => void;
}

function inside(b: Box, e: NeonEvent): boolean {
	return e.locationX >= b.x && e.locationX < b.x + b.width && e.locationY >= b.y && e.locationY < b.y + b.height;
}

// A press places the cursor, a double or triple press selects a word or line, and dragging
// extends it, scrolling when the pointer leaves the text; a press on a fold toggle or a fold's
// placeholder folds or unfolds, and one on an open list or menu picks its entry.
export function createEditorPointer(parts: PointerParts): EditorPointer {
	const { editor, folds, viewport, surface, hover } = parts;
	const { completer, signer, occurrences, references, actions, outline, renamer } = parts.assists;
	const doc = editor.doc;
	const gutter = createHeld<boolean>(false);
	let gesture: Gesture | null = null;
	let lastPress = 0.0;
	let lastOffset = -1;
	let clicks = 0;

	const folded = (e: NeonEvent): boolean => {
		if (e.shiftKey || e.altKey) { return false; }
		const grid = surface.grid();
		const p: FoldPress = foldPressAt(doc, viewport.frameNow(), e.locationX, e.locationY, grid.cellWidth, grid.rowHeight);
		if (p.hit == FoldHit.Placeholder) { return folds.unfoldShown(doc, p.at); }
		if (p.hit != FoldHit.Toggle) { return false; }
		const toggle = folds.toggleAt(doc, p.at, true);
		if (toggle == Toggle.Folded) { return folds.unfoldLine(doc, p.at); }
		return toggle == Toggle.Open && folds.foldLine(editor, p.at);
	};

	const hovered = (e: NeonEvent): void => {
		const grid = surface.grid();
		gutter.set(overGutter(e.locationX, doc.lineCount(), grid.cellWidth));
		const card = hover.at();
		const menu = parts.menu();
		if (card !== null && inside((card as CardAt).box, e)) { return; }
		if (menu !== null && inside((menu as MenuShown).place.box, e)) { return; }
		hover.over(offsetUnder(doc, viewport.frameNow(), e.locationX, e.locationY, grid.cellWidth, grid.rowHeight));
	};

	const notched = (e: NeonEvent): boolean => {
		const across = sideways(e.deltaX, e.deltaY, e.shiftKey);
		return across != 0 ? viewport.slide(across) : viewport.wheel(e.deltaY);
	};

	const panned = (e: NeonEvent): boolean => {
		const grid = surface.grid();
		if (grid.rowHeight <= 0 || grid.cellWidth <= 0) { return false; }
		return viewport.pan(-e.deltaY / grid.rowHeight, e.deltaX / grid.cellWidth);
	};

	return {
		overGutter: gutter.value,
		pressed: (e: NeonEvent): void => {
			hover.hide();
			if (renamer.renaming() !== null) { renamer.cancel(); }
			references.close();
			outline.close();
			parts.palette.close();
			const grid = surface.grid();
			const list = parts.list();
			if (actions.shown() && list !== null && e.button == PRIMARY_BUTTON && inside((list as ListShown).place.box, e)) {
				actions.pick(entryAt(list as ListShown, e.locationY, grid.rowHeight));
				return;
			}
			actions.close();
			if (grid.cellWidth <= 0 || e.button != PRIMARY_BUTTON) { return; }
			const menu = parts.menu();
			if (menu !== null && inside((menu as MenuShown).place.box, e)) {
				const m = menu as MenuShown;
				completer.pick(m.top + (Math.floor((e.locationY - m.place.box.y - POPUP_BORDER) / grid.rowHeight) as int32));
				parts.run("confirmCompletion");
				return;
			}
			completer.hide();
			if (folded(e)) { return; }
			const offset = offsetAt(doc, viewport.frameNow(), e.locationX, e.locationY, grid.cellWidth, grid.rowHeight);
			const now = performance.now();
			clicks = clicksAfter(clicks, now - lastPress, offset == lastOffset, MULTI_CLICK_MS);
			lastPress = now;
			lastOffset = offset;
			gesture = press(editor, offset, clicks, e.shiftKey, e.altKey);
			signer.moved(null);
			occurrences.moved();
		},
		moved: (e: NeonEvent): void => {
			if (!e.pressed) {
				hovered(e);
				return;
			}
			if (gesture === null) { return; }
			const grid = surface.grid();
			const rows = dragScrollRows(e.locationY, surface.area().height, grid.rowHeight);
			if (rows != 0) { viewport.nudge(rows); }
			drag(editor, gesture as Gesture, offsetAt(doc, viewport.frameNow(), e.locationX, e.locationY, grid.cellWidth, grid.rowHeight));
			signer.moved(null);
			occurrences.moved();
			viewport.revealDragged();
		},
		released: (e: NeonEvent): void => { gesture = null; },
		wheeled: (e: NeonEvent): void => {
			if (e.deltaMode == DOM_DELTA_PIXEL ? panned(e) : notched(e)) {
				hover.hide();
				signer.dismiss();
			}
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { DOM_DELTA_LINE, neonEvent } from "../../../../../../neon/src/render/event";
	import { Document } from "../../../../model/core/document";
	import { primaryRange } from "../../../../model/core/selection";
	import { Place } from "../../../../model/assist/references";
	import { defaultKeymap } from "../../../../input/keymap";
	import { commands } from "../../../../commands/index";
	import { gutterWidth } from "../../../../view/frame";
	import { fenceHighlighter } from "../../../../syntax/fences";
	import { Grid } from "../../ui/grid";
	import { createHover } from "../hover/hoverState";
	import { paletteOf } from "../palette/palettePicker";
	import { createAssists } from "./assists";
	import { createEditorTicks } from "./editorTicks";
	import { Area } from "./surface";
	import { createViewport } from "./viewportState";

	function pointerOn(editor: Editor): [EditorPointer, ViewportState] {
		return createRoot<[EditorPointer, ViewportState]>((d: () => void): [EditorPointer, ViewportState] => {
			const folds = new Folds(null);
			const ticks = createEditorTicks(editor, folds);
			const assists = createAssists(editor, null, (m: string): void => {}, (p: Place): string | null => null, (from: int32, to: int32): void => {});
			const viewport = createViewport(editor, folds, assists.hints, assists.hintsSeen, ticks);
			const surface: Surface = {
				doc: editor.doc,
				frame: viewport.frame,
				grid: accessor((): Grid => ({ cellWidth: 10, rowHeight: 20 })),
				area: accessor((): Area => ({ width: 400, height: 200 })),
			};
			const pointer = createEditorPointer({
				editor,
				folds,
				viewport,
				surface,
				assists,
				palette: paletteOf(commands(), defaultKeymap(), [], (): void => {}),
				hover: createHover(null, surface, fenceHighlighter()),
				menu: accessor((): MenuShown | null => null),
				list: accessor((): ListShown | null => null),
				run: (name: string): void => {},
			});
			return [pointer, viewport];
		});
	}

	function at(type: string, x: float64, y: float64, pressed: boolean): NeonEvent {
		return { ...neonEvent(type), button: pressed ? PRIMARY_BUTTON : 0, pressed, locationX: x, locationY: y };
	}

	test "a drag beside or under the find bar leaves the text where it is, and stops at the first line" {
		const editor = new Editor(new Document("alpha beta\n".repeat(100)));
		const [pointer, viewport] = pointerOn(editor);
		viewport.resize({ columns: 40, rows: 10 });
		viewport.scroll(20);
		viewport.cover({ rows: 3, column: 10 });
		const textX = gutterWidth(100) * 10.0;
		pointer.pressed(at("pointerdown", textX + 60, 45, true));
		pointer.moved(at("pointermove", textX + 70, 45, true));
		assert viewport.now().line == 20 && editor.selections.primaryRange().head == 22 * 11 + 7;
		viewport.scroll(-20);
		pointer.moved(at("pointermove", textX + 70, -200, true));
		assert viewport.now().sub == 0 && editor.selections.primaryRange().head == 7;
	}

	test "a press places the cursor, a second press selects the word, a drag extends it, and a wheel scrolls by notches, a pan by pixels" {
		const lines: string[] = [];
		for (let i = 0; i < 100; i++) { lines.push("alpha beta"); }
		const editor = new Editor(new Document(lines.join("\n")));
		const [pointer, viewport] = pointerOn(editor);
		viewport.resize({ columns: 40, rows: 10 });
		flush();
		const textX = gutterWidth(100) * 10.0;
		pointer.pressed(at("pointerdown", textX + 72, 25, true));
		assert editor.selections.primaryRange().head == 18;
		pointer.pressed(at("pointerdown", textX + 72, 25, true));
		const word = editor.selections.primaryRange();
		assert word.start() == 17 && word.end() == 21;
		pointer.moved(at("pointermove", textX + 2, 45, true));
		pointer.released(at("pointerup", textX + 2, 45, false));
		assert editor.selections.primaryRange().start() == 17 && editor.selections.primaryRange().end() == 27;
		pointer.moved(at("pointermove", 5, 45, false));
		flush();
		assert pointer.overGutter();
		pointer.wheeled({ ...neonEvent("wheel"), deltaMode: DOM_DELTA_LINE, deltaY: -1 });
		flush();
		assert viewport.view().line == 3;
		pointer.wheeled({ ...neonEvent("wheel"), deltaMode: DOM_DELTA_PIXEL, deltaY: -40 });
		flush();
		assert viewport.view().line == 5;
	}
}
