import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { Document } from "../../../../model/core/document";
import { Selections, primaryRange } from "../../../../model/core/selection";
import { References } from "../../../../model/assist/references";
import { CodeActions } from "../../../../model/assist/actions";
import { scrolledTop } from "../../../../view/cells";
import { gutterWidth } from "../../../../view/frame";
import { useLook } from "../../../theme";
import { NO_BOX } from "../../ui/overlay";
import { POPUP_BORDER, Placement, menuPlaced } from "../../ui/popup";
import { PopupList } from "../../ui/popupList";
import { Row } from "../../content/lineRow";
import { MENU_ROWS } from "../completion/completionMenu";
import { actionColumns, actionRow } from "../actions/actionList";
import { Anchor, Surface, anchorOf } from "../editor/surface";
import { referenceColumns, referenceRow, whereColumns } from "./referenceList";

// The places found or the code actions offered, under the cursor's row: places from the text's
// left edge, actions from the cursor.
export struct ListShown {
	place: Placement;
	actions: boolean;
	count: int32;
	selected: int32;
	columns: int32;
	where: int32;
	top: int32;
}

export function createListPlace(
	references: References,
	actions: CodeActions,
	seen: Accessor<int32>,
	selections: Accessor<Selections>,
	surface: Surface,
): Accessor<ListShown | null> {
	const doc = surface.doc;
	return createMemo<ListShown | null>((prev: ListShown | null): ListShown | null => {
		seen();
		const head = selections().primaryRange().head;
		const f = surface.frame();
		const grid = surface.grid();
		const area = surface.area();
		const acting = actions.shown();
		if (!acting && !references.shown()) { return null; }
		const at = anchorOf(doc, f, grid, head);
		if (at === null) { return null; }
		const a = at as Anchor;
		const places = references.places();
		const count = acting ? actions.actions().length as int32 : places.length as int32;
		const selected = acting ? actions.selected : references.selected;
		const columns = acting ? actionColumns(actions.actions()) : referenceColumns(doc, places);
		const x = acting ? a.x : gutterWidth(doc.lineCount()) * grid.cellWidth;
		const place = menuPlaced(columns, Math.min(count, MENU_ROWS), x, a.row, f.view.rows, grid.rowHeight, grid.cellWidth, area.width);
		const top = scrolledTop(prev === null ? 0 : (prev as ListShown).top, selected, place.rows, count);
		return { place, actions: acting, count, selected, columns, where: acting ? 0 : whereColumns(doc, places), top };
	});
}

// The entry a press at `y` lands on in a list shown at `shown`.
export function entryAt(shown: ListShown, y: float64, rowHeight: float64): int32 {
	return shown.top + (Math.floor((y - shown.place.box.y - POPUP_BORDER) / rowHeight) as int32);
}

export function ListPopup(props: {
	doc: Document;
	references: References;
	actions: CodeActions;
	shown: Accessor<ListShown | null>;
}): NeonNode {
	const { doc, references, actions } = props;
	const look = useLook();
	const at = (): ListShown => props.shown() as ListShown;
	return <PopupList
		shown={props.shown() !== null}
		box={props.shown() === null ? NO_BOX : at().place.box}
		capacity={props.shown() === null ? 0 : at().place.rows}
		count={props.shown() === null ? 0 : at().count}
		selected={props.shown() === null ? -1 : at().selected}
		columns={props.shown() === null ? 0 : at().columns}
		top={props.shown() === null ? 0 : at().top}
		row={(k: int32, columns: int32): Row => {
			const s = at();
			return s.actions ? actionRow(look, actions.actions()[k], columns) : referenceRow(look, doc, references.places()[k], s.where, columns);
		}}
	/>;
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Editor } from "../../../../model/core/editor";
	import { Edit } from "../../../../model/core/document";
	import { single } from "../../../../model/core/selection";
	import { Place, Seek } from "../../../../model/assist/references";
	import { CodeAction } from "../../../../model/assist/actions";
	import { Inlay } from "../../../../model/assist/inlays";
	import { Frame, framed } from "../../../../view/frame";
	import { Viewport } from "../../../../view/viewport";
	import { Grid } from "../../ui/grid";
	import { mounted, textsIn } from "../../ui/testing";
	import { createVersion } from "../../ui/tracked";
	import { Area } from "../editor/surface";

	test "the places found list under the cursor's row from the text's edge, and a press picks by row" {
		const editor = new Editor(new Document("let a = 1;\nlet b = a;\nlet c = a;\n"));
		editor.select(single(4));
		const [seen, changed] = createVersion();
		const references = new References(editor, {
			ask: (seek: Seek, offset: int32, done: (found: Place[] | null) => void): int32 => {
				done([
					{ uri: "file:///a.ms", line: 1, character: 8, here: [19, 20] },
					{ uri: "file:///a.ms", line: 2, character: 8, here: [30, 31] },
				]);
				return 1;
			},
			cancel: (id: int32): void => {},
			refusal: (seek: Seek): string => "",
		}, (message: string): void => {}, changed, (p: Place): string | null => null, (from: int32, to: int32): void => {});
		const actions = new CodeActions(editor, {
			ask: (from: int32, to: int32, done: (found: CodeAction[] | null) => void): int32 => -1,
			apply: (action: CodeAction, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 => -1,
			cancel: (id: int32): void => {},
		}, (message: string): void => {}, changed);
		const view: Viewport = { line: 0, sub: 0, left: 0, rows: 10, cols: 74, pending: 0 };
		const f: Frame = { view, rows: framed(editor.doc, view, 0, (line: int32): Inlay[] => []), inlays: [], folds: [], origin: 0 };
		const surface: Surface = {
			doc: editor.doc,
			frame: accessor((): Frame => f),
			grid: accessor((): Grid => ({ cellWidth: 10, rowHeight: 20 })),
			area: accessor((): Area => ({ width: 800, height: 400 })),
		};
		const shown = createRoot<Accessor<ListShown | null>>((d: () => void): Accessor<ListShown | null> =>
			createListPlace(references, actions, seen, accessor((): Selections => editor.selections), surface));
		const root = mounted(<ListPopup doc={editor.doc} references={references} actions={actions} shown={shown()} />);
		assert shown() === null;
		references.find(Seek.References);
		flush();
		const s = shown() as ListShown;
		assert s.count == 2 && s.place.box.y == 20 && textsIn(root).length == 2;
		assert entryAt(s, s.place.box.y + POPUP_BORDER + 25, 20) == 1;
	}
}
