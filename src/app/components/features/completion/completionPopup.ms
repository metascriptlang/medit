import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { Selections, primaryRange } from "../../../../model/core/selection";
import { Completer } from "../../../../model/assist/completer";
import { Choice, Completion, queryAt } from "../../../../model/assist/completion";
import { scrolledTop } from "../../../../view/cells";
import { PANEL } from "../../../theme";
import { Box, NO_BOX } from "../../ui/overlay";
import { Placement, menuPlaced } from "../../ui/popup";
import { tracked } from "../../ui/tracked";
import { Card, Highlight, cardOf } from "../../content/card";
import { HoverCard, cardSize } from "../hover/hoverCard";
import { Anchor, Surface, anchorOf } from "../editor/surface";
import { CompletionMenu, MENU_ROWS, menuColumns } from "./completionMenu";

const ASIDE_GAP: float64 = 4;
const ASIDE_MIN_COLUMNS: int32 = 30;
const ASIDE_MAX_COLUMNS: int32 = 60;
const NO_CARD: Card = { rows: [], columns: 0 };

// The menu under the word being completed, scrolled to keep its selected choice in view.
export struct MenuShown {
	place: Placement;
	columns: int32;
	top: int32;
}

// The selected choice's documentation beside the menu, on the side with more room.
export struct Aside {
	card: Card;
	box: Box;
}

export interface CompletionPlace {
	menu: Accessor<MenuShown | null>;
	aside: Accessor<Aside | null>;
}

export function createCompletionPlace(
	completer: Completer,
	seen: Accessor<int32>,
	selections: Accessor<Selections>,
	surface: Surface,
	highlight: Highlight,
): CompletionPlace {
	const doc = surface.doc;
	const menu = createMemo<MenuShown | null>((prev: MenuShown | null): MenuShown | null => {
		seen();
		const head = selections().primaryRange().head;
		const f = surface.frame();
		const grid = surface.grid();
		const area = surface.area();
		if (!completer.shown()) { return null; }
		const query = queryAt(doc, head);
		const word = query === null ? head : head - ((query as string).byteLength as int32);
		const at = anchorOf(doc, f, grid, word);
		if (at === null) { return null; }
		const a = at as Anchor;
		const total = completer.choices.length as int32;
		const columns = menuColumns(completer.items, completer.choices);
		const place = menuPlaced(columns, Math.min(total, MENU_ROWS), a.x, a.row, f.view.rows, grid.rowHeight, grid.cellWidth, area.width);
		const top = scrolledTop(prev === null ? 0 : (prev as MenuShown).top, completer.selected, place.rows, total);
		return { place, columns, top };
	});
	const aside = createMemo<Aside | null>((): Aside | null => {
		const shown = menu();
		if (shown === null) { return null; }
		const m = (shown as MenuShown).place;
		const grid = surface.grid();
		const area = surface.area();
		const item = completer.selectedItem();
		const text = item === null ? "" : (item as Completion).documentation;
		const right = area.width - m.box.x - m.box.width - ASIDE_GAP;
		const left = m.box.x - ASIDE_GAP;
		const room = Math.floor(Math.max(right, left) / grid.cellWidth) as int32;
		if (text.trim().byteLength == 0 || room < ASIDE_MIN_COLUMNS) { return null; }
		const card = cardOf([], text, Math.min(room, ASIDE_MAX_COLUMNS), highlight);
		const [width, height] = cardSize(card, grid.rowHeight, grid.cellWidth);
		const box: Box = {
			x: right >= left ? m.box.x + m.box.width + ASIDE_GAP : m.box.x - ASIDE_GAP - width,
			y: m.above ? Math.max(0, m.box.y + m.box.height - height) : m.box.y,
			width,
			height,
			color: PANEL,
		};
		return { card, box };
	});
	return { menu, aside };
}

export function CompletionPopup(props: {
	completer: Completer;
	seen: Accessor<int32>;
	place: CompletionPlace;
}): NeonNode {
	const completer = props.completer;
	const { menu, aside } = props.place;
	const shown = (): MenuShown => menu() as MenuShown;
	return <>
		<CompletionMenu
			shown={menu() !== null}
			box={menu() === null ? NO_BOX : shown().place.box}
			capacity={menu() === null ? 0 : shown().place.rows}
			items={tracked(props.seen, (): Completion[] => completer.items)}
			choices={tracked(props.seen, (): Choice[] => completer.choices)}
			selected={tracked(props.seen, (): int32 => completer.selected)}
			columns={menu() === null ? 0 : shown().columns}
			top={menu() === null ? 0 : shown().top}
		/>
		<HoverCard
			shown={aside() !== null}
			box={aside() === null ? NO_BOX : (aside() as Aside).box}
			card={aside() === null ? NO_CARD : (aside() as Aside).card}
		/>
	</>;
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Editor } from "../../../../model/core/editor";
	import { Document } from "../../../../model/core/document";
	import { single } from "../../../../model/core/selection";
	import { Provider } from "../../../../model/assist/completer";
	import { Inlay } from "../../../../model/assist/inlays";
	import { Frame, framed } from "../../../../view/frame";
	import { Viewport } from "../../../../view/viewport";
	import { mounted, textsIn, TEST_GRID } from "../../ui/testing";
	import { createVersion } from "../../ui/tracked";
	import { Grid } from "../../ui/grid";
	import { Tone } from "../../../../view/tone";
	import { Area } from "../editor/surface";

	function item(label: string, documentation: string): Completion {
		return {
			label, detail: "", documentation, filterText: label, sortText: null, kind: 6, deprecated: false,
			newText: label, replaceFrom: 0, replaceTo: 0, insertTo: null, at: 0, extra: [], extraAt: 0,
			resolved: true, raw: "",
		};
	}

	test "the menu opens under the word being completed, its documentation beside it" {
		const editor = new Editor(new Document("x = co\n"));
		editor.select(single(6));
		const [seen, changed] = createVersion();
		const provider: Provider = {
			ask: (offset: int32, trigger: string | null, done: (items: Completion[], incomplete: boolean) => void): int32 => {
				done([item("console", "The console, which prints what it is handed to the terminal."), item("const", "")], false);
				return 1;
			},
			resolve: (c: Completion, done: (resolved: Completion) => void): boolean => false,
			cancel: (id: int32): void => {},
			triggers: (): string[] => [],
		};
		const completer = new Completer(editor, provider, changed);
		const view: Viewport = { line: 0, sub: 0, left: 0, rows: 10, cols: 74, pending: 0 };
		const f: Frame = { view, rows: framed(editor.doc, view, 0, (line: int32): Inlay[] => []), inlays: [], folds: [], origin: 0 };
		const surface: Surface = {
			doc: editor.doc,
			frame: accessor((): Frame => f),
			grid: accessor((): Grid => TEST_GRID),
			area: accessor((): Area => ({ width: 800, height: 200 })),
		};
		const place = createRoot<CompletionPlace>((d: () => void): CompletionPlace =>
			createCompletionPlace(completer, seen, accessor((): Selections => editor.selections), surface, (s: string, l: string): Tone[] | null => null));
		const root = mounted(<CompletionPopup completer={completer} seen={seen()} place={place} />);
		completer.update(null);
		flush();
		const m = place.menu() as MenuShown;
		assert m.place.box.y == 20 && m.place.rows == 2 && textsIn(root)[0] == "console";
		assert place.aside() !== null && (place.aside() as Aside).box.x > m.place.box.x + m.place.box.width;
	}
}
