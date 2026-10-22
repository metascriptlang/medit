import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect, onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { createStyles, styleOf } from "../../../../../../neon/src/macros/ui/style";
import { TextInput, TextInputHandle, TextSelection, View } from "../../../../../../neon/src/components/primitives";
import { FIELD, FONT_SIZE, FOREGROUND } from "../../../theme";
import { Renamer, Renaming } from "../../../../model/assist/rename";
import { Box, NO_BOX } from "../../ui/overlay";
import { tracked } from "../../ui/tracked";
import { Anchor, Surface, anchorOf } from "../editor/surface";

const RENAME_COLUMNS: int32 = 30;

const styles = createStyles({
	field: {
		height: 26,
		paddingLeft: 6,
		backgroundColor: FIELD,
		color: FOREGROUND,
		fontSize: FONT_SIZE,
	},
});

export function RenameField(props: {
	shown: Accessor<boolean>;
	box: Accessor<Box>;
	name: Accessor<string>;
	selection: Accessor<TextSelection>;
	changed: (text: string) => void;
	confirmed: () => void;
	cancelled: () => void;
}): NeonNode {
	const key = (e: NeonEvent): void => {
		match (e.key) {
			"Escape" => { props.cancelled(); }
			"Enter" => { props.confirmed(); }
			_ => {}
		}
	};
	return <Show when={props.shown()}>
		<View style={{ position: "absolute", left: props.box().x, top: props.box().y, width: props.box().width }}>
			<TextInput
				style={styles.field}
				value={props.name()}
				selection={props.selection()}
				ref={(input: TextInputHandle): void => { onSettled((): Cleanup | null => { input.focus(); return null; }); }}
				onChangeText={props.changed}
				onKeyDown={key}
			/>
		</View>
	</Show>;
}

// The field for the new name under the symbol being renamed, which starts as the old name with
// the part the server names selected. The cursor is revealed when renaming starts, and the editor
// takes the focus back when it ends.
export function RenamePopup(props: {
	renamer: Renamer;
	seen: Accessor<int32>;
	surface: Surface;
	reveal: () => void;
	focus: () => void;
}): NeonNode {
	const { renamer, surface } = props;
	const doc = surface.doc;
	let typed = "";
	const [name, setName] = createSignal<string>("");
	const [selection, setSelection] = createSignal<TextSelection>({ start: 0, end: 0 });
	const renaming = createMemo<Renaming | null>((): Renaming | null => tracked(props.seen, (): Renaming | null => renamer.renaming()));
	createEffect<Renaming | null>(
		(prev: Renaming | null): Renaming | null => renaming(),
		(r: Renaming | null, prev: Renaming | null): Cleanup | null => {
			if (r === null) {
				if (prev !== null) { props.focus(); }
				return null;
			}
			const at = r as Renaming;
			typed = at.old;
			setName(at.old);
			setSelection({ start: at.old.byteSlice(0, at.selectFrom).length, end: at.old.byteSlice(0, at.selectTo).length });
			props.reveal();
			return null;
		},
	);
	const box = createMemo<Box>((prev: Box | null): Box => {
		const r = renaming();
		const f = surface.frame();
		const grid = surface.grid();
		const area = surface.area();
		const kept = prev === null ? NO_BOX : prev as Box;
		if (r === null) { return kept; }
		const at = anchorOf(doc, f, grid, (r as Renaming).from);
		if (at === null) { return kept; }
		const width = Math.min(area.width, RENAME_COLUMNS * grid.cellWidth);
		const x = Math.max(0, Math.min((at as Anchor).x, area.width - width));
		return { x, y: ((at as Anchor).row + 1) * grid.rowHeight, width, height: 0, color: "" };
	});
	return <RenameField
		shown={renaming() !== null}
		box={box()}
		name={name()}
		selection={selection()}
		changed={(text: string): void => {
			typed = text;
			setName(text);
		}}
		confirmed={(): void => { renamer.confirm(typed); }}
		cancelled={(): void => { renamer.cancel(); }}
	/>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { MockNode } from "../../../../../../neon/src/render/host";
	import { Editor } from "../../../../model/core/editor";
	import { Document, Edit } from "../../../../model/core/document";
	import { single } from "../../../../model/core/selection";
	import { Inlay } from "../../../../model/assist/inlays";
	import { Frame, framed } from "../../../../view/frame";
	import { Viewport } from "../../../../view/viewport";
	import { Grid } from "../../ui/grid";
	import { TEST_GRID, mounted } from "../../ui/testing";
	import { createVersion } from "../../ui/tracked";
	import { Area } from "../editor/surface";

	function inputIn(n: MockNode): MockNode | null {
		if (n.tag == "input" || n.tag == "textinput") { return n; }
		for (const c of n.children) {
			const found = inputIn(c);
			if (found !== null) { return found; }
		}
		return null;
	}

	test "the rename field opens under the symbol with its old name, and the editor takes the focus back after" {
		const editor = new Editor(new Document("let name = 1;
"));
		editor.select(single(5));
		const [seen, changed] = createVersion();
		const renamer = new Renamer(editor, {
			prepares: (): boolean => false,
			prepare: (offset: int32, done: (range: [int32, int32] | null, error: string | null) => void): int32 => -1,
			rename: (offset: int32, name: string, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 => -1,
			cancel: (id: int32): void => {},
		}, (m: string): void => {}, changed);
		const view: Viewport = { line: 0, sub: 0, left: 0, rows: 10, cols: 74, pending: 0 };
		const f: Frame = { view, rows: framed(editor.doc, view, 0, (line: int32): Inlay[] => []), inlays: [], folds: [], origin: 0 };
		const surface: Surface = {
			doc: editor.doc,
			frame: accessor((): Frame => f),
			grid: accessor((): Grid => TEST_GRID),
			area: accessor((): Area => ({ width: 800, height: 200 })),
		};
		let revealed = 0;
		let focused = 0;
		const root = mounted(<RenamePopup
			renamer={renamer}
			seen={seen()}
			surface={surface}
			reveal={(): void => { revealed += 1; }}
			focus={(): void => { focused += 1; }}
		/>);
		assert inputIn(root) === null;
		renamer.start();
		flush();
		const input = inputIn(root);
		assert input !== null && revealed == 1 && focused == 0;
		renamer.cancel();
		flush();
		assert inputIn(root) === null && focused == 1;
	}
}
