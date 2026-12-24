import { NeonNode } from "../../../../../../neon/src/render/node";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { MenuMove } from "../../../../model/lists/menu";
import { Box } from "../../ui/overlay";
import { Picker } from "../../ui/picker";
import { tracked } from "../../ui/tracked";
import { Surface } from "../editor/surface";
import { pickerOver } from "../outline/outlinePicker";
import { Command } from "../../../../commands/index";
import { Palette } from "../../../../model/workspace/palette";
import { Keymap } from "../../../../input/keymap";
import { Look, useLook } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";
import { matchedSpans } from "../../content/rowSpans";

const KEY_GAP: int32 = 2;
const MIN_COLUMNS: int32 = 30;
const MAX_COLUMNS: int32 = 70;

export function paletteOf(
	table: Map<string, Command>,
	keymap: Keymap,
	modal: Keymap[],
	changed: () => void,
): Palette {
	const hidden = new Set<string>();
	for (const keys of modal) {
		for (const name of keys.commands()) { hidden.add(name); }
	}
	const names: string[] = [];
	for (const name of table.keys()) {
		if (!hidden.has(name)) { names.push(name); }
	}
	return new Palette(names, keymap.firstKeys(), changed);
}

export function paletteColumns(palette: Palette): int32 {
	let titles = 0;
	let keys = 0;
	for (const c of palette.all()) {
		titles = Math.max(titles, cellsOf(c.title));
		keys = Math.max(keys, cellsOf(c.key));
	}
	return Math.min(MAX_COLUMNS, Math.max(MIN_COLUMNS, titles + KEY_GAP + keys));
}

export function paletteRow(look: Look, palette: Palette, k: int32, columns: int32): Row {
	const listed = palette.rows()[k];
	const base: Style = { color: look.foreground };
	const matched: Style = { color: look.foreground, textDecorationLine: "underline", textDecorationColor: look.foreground };
	const c = palette.command(listed.index);
	const keyCells = cellsOf(c.key);
	const title = clipped(c.title, columns - keyCells - KEY_GAP);
	const spans: TextSpan[] = [];
	const used = matchedSpans(title, listed.positions, 0, base, matched, spans);
	spans.push({ text: " ".repeat(Math.max(0, columns - used - keyCells)), style: base });
	if (keyCells > 0) { spans.push({ text: c.key, style: { color: look.muted } }); }
	return { spans };
}

// The commands to pick from by name; the one picked runs once the picker has closed.
export function PalettePopup(props: {
	palette: Palette;
	seen: Accessor<int32>;
	surface: Surface;
	run: (name: string) => void;
	closed: () => void;
}): NeonNode {
	const { palette, surface } = props;
	const look = useLook();
	return <Picker
		placeholder="command"
		shown={tracked(props.seen, (): boolean => palette.shown())}
		box={tracked(props.seen, (): Box => pickerOver(surface, paletteColumns(palette), palette.rows().length as int32, look.padding))}
		count={tracked(props.seen, (): int32 => palette.rows().length as int32)}
		selected={tracked(props.seen, (): int32 => palette.selected)}
		row={(k: int32, columns: int32): Row => {
			props.seen();
			return paletteRow(look, palette, k, columns);
		}}
		onQuery={(text: string): void => { palette.search(text); }}
		onMove={(m: MenuMove): void => { palette.move(m); }}
		onConfirm={(): void => {
			const name = palette.confirm();
			props.closed();
			if (name !== null) { props.run(name as string); }
		}}
		onCancel={(): void => {
			palette.close();
			props.closed();
		}}
	/>;
}

when (testBuild) {
	import { commands } from "../../../../commands/index";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Document } from "../../../../model/core/document";
	import { Frame } from "../../../../view/frame";
	import { Viewport } from "../../../../view/viewport";
	import { Grid } from "../../ui/grid";
	import { TEST_GRID, mounted, textsIn } from "../../ui/testing";
	import { DEFAULT_LOOK, MUTED } from "../../../theme";
	import { createVersion } from "../../ui/tracked";
	import { Area } from "../editor/surface";
	import { completionKeymap, defaultKeymap, listKeymap, signatureKeymap } from "../../../../input/keymap";

	test "every command but those of an open list is offered, each row its title, then its first key muted" {
		const modal = [completionKeymap(), listKeymap(), signatureKeymap(true)];
		const palette = paletteOf(commands(), defaultKeymap(), modal, (): void => {});
		const offered = new Set<string>();
		for (const c of palette.all()) { offered.add(c.name); }
		assert offered.has("palette") && offered.has("toggleComments") && offered.has("showCompletions");
		assert !offered.has("confirmCompletion") && !offered.has("listNext") && !offered.has("hideSignatureHelp");
		palette.open();
		palette.search("toggle comments");
		const columns = paletteColumns(palette);
		const row = paletteRow(DEFAULT_LOOK, palette, 0, columns).spans;
		assert row[0].text == "toggle comments" && row[0].style.textDecorationLine == "underline";
		const key = row[row.length - 1];
		assert key.text == "ctrl+/" && key.style.color == MUTED;
		let cells = 0;
		for (const s of row) { cells += cellsOf(s.text); }
		assert cells == columns;
	}

	test "the palette shows over the editor while open and lists the commands that match" {
		const [seen, changed] = createVersion();
		const palette = paletteOf(commands(), defaultKeymap(), [], changed);
		const view: Viewport = { line: 0, sub: 0, left: 0, rows: 20, cols: 74, pending: 0 };
		const f: Frame = { view, rows: [], inlays: [], folds: [], origin: 0 };
		const surface: Surface = {
			doc: new Document(""),
			frame: accessor((): Frame => f),
			grid: accessor((): Grid => TEST_GRID),
			area: accessor((): Area => ({ width: 800, height: 400 })),
		};
		const root = mounted(<PalettePopup palette={palette} seen={seen()} surface={surface} run={(name: string): void => {}} closed={(): void => {}} />);
		assert textsIn(root).length == 0;
		palette.open();
		palette.search("toggle comments");
		flush();
		assert textsIn(root).some((t: string): boolean => t.startsWith("toggle comments"));
	}
}
