import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor, createSignal, untrack } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { QuickOpen } from "../../../../model/workspace/quickOpen";
import { MenuMove } from "../../../../model/lists/menu";
import { usePlatform } from "../../../platform";
import { Box } from "../../ui/overlay";
import { Grid, useGrid } from "../../ui/grid";
import { PICKER_ROWS, Picker, pickerBox } from "../../ui/picker";
import { tracked } from "../../ui/tracked";
import { FOREGROUND, MUTED, PADDING } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";
import { matchedSpans } from "../../content/rowSpans";

const MIN_COLUMNS: int32 = 30;
const MAX_COLUMNS: int32 = 80;

function nameStart(path: string): int32 {
	for (let i = (path.byteLength as int32) - 1; i >= 0; i--) {
		if (path.byteAt(i) == "/".code) { return i + 1; }
	}
	return 0;
}

export function quickOpenColumns(width: float64, cellWidth: float64, padding: float64): int32 {
	if (cellWidth <= 0) { return MIN_COLUMNS; }
	const room = Math.floor((width - 2 * padding) / cellWidth) as int32;
	return Math.max(0, Math.min(MAX_COLUMNS, room));
}

export function fileRow(path: string, positions: int32[], columns: int32): Row {
	const start = nameStart(path);
	const name = path.byteSlice(start, path.byteLength);
	const dir = start > 0 ? path.byteSlice(0, start - 1) : "";
	const base: Style = { color: FOREGROUND };
	const matched: Style = { color: FOREGROUND, textDecorationLine: "underline", textDecorationColor: FOREGROUND };
	const muted: Style = { color: MUTED };
	const mutedMatch: Style = { color: MUTED, textDecorationLine: "underline", textDecorationColor: MUTED };
	const spans: TextSpan[] = [];
	const shownName = clipped(name, columns);
	let used = matchedSpans(shownName, positions.filter((p: int32): boolean => p >= start).map((p: int32): int32 => p - start), 0, base, matched, spans);
	if (dir.byteLength > 0 && used + 2 <= columns) {
		spans.push({ text: " ", style: muted });
		used += 1 + matchedSpans(clipped(dir, columns - used - 1), positions.filter((p: int32): boolean => p < start - 1), 0, muted, mutedMatch, spans);
	}
	if (used < columns) { spans.push({ text: " ".repeat(columns - used), style: muted }); }
	return { spans };
}

export function quickOpenRow(q: QuickOpen, k: int32, columns: int32): Row {
	const listed = q.rows()[k];
	return fileRow(q.path(listed), listed.positions, columns);
}

export function switcherColumns(paths: string[]): int32 {
	let columns = MIN_COLUMNS;
	for (const p of paths) { columns = Math.max(columns, Math.min(MAX_COLUMNS, cellsOf(p) + 1)); }
	return columns;
}

// A picker's box over a window `width` by `height`: as wide as the window allows and as tall as
// its rows, leaving room for the field and a few lines of the window.
export function listedBox(total: int32, width: float64, height: float64, g: Grid): Box {
	const columns = quickOpenColumns(width, g.cellWidth, PADDING);
	const rows = g.rowHeight <= 0 ? 1 : Math.max(1, Math.min(PICKER_ROWS, (Math.floor(height / g.rowHeight) as int32) - 4));
	return pickerBox(columns, total, rows, g.rowHeight, width, g.cellWidth, g.rowHeight, PADDING);
}

// The project's files to pick from, the recent tabs first. `onPick` gets the chosen file's key and
// the 1-based line and column typed after it, when there are.
export function QuickOpenPicker(props: {
	recent: Accessor<string[]>;
	current: Accessor<string | null>;
	width: Accessor<float64>;
	height: Accessor<float64>;
	onPick: (key: string, line: int32 | null, column: int32 | null) => void;
	onClose: () => void;
}): NeonNode {
	const disk = usePlatform().disk;
	const grid = useGrid();
	const [seen, see] = createSignal<int32>(0, { equals: false });
	let changed = (): void => {};
	const model = new QuickOpen((): void => { changed(); });
	model.files(disk.files());
	untrack<void>((): void => {
		const current = props.current();
		model.history(props.recent().map((k: string): string => disk.shown(k)), current === null ? null : disk.shown(current as string));
	});
	model.show();
	changed = (): void => { see(0); };
	const total = createMemo<int32>((): int32 => {
		seen();
		return model.rows().length as int32;
	});
	const pick = (): void => {
		const chosen = model.chosen();
		const line = model.line();
		const column = model.column();
		props.onClose();
		if (chosen !== null) { props.onPick(disk.keyOf(chosen as string), line, column); }
	};
	return <Picker
		placeholder="file"
		shown={true}
		box={listedBox(total(), props.width(), props.height(), grid())}
		count={total()}
		selected={tracked(seen, (): int32 => model.selected)}
		row={(k: int32, columns: int32): Row => {
			seen();
			return quickOpenRow(model, k, columns);
		}}
		onQuery={(text: string): void => { model.query(text); }}
		onMove={(m: MenuMove): void => { model.move(m); }}
		onConfirm={pick}
		onCancel={props.onClose}
	/>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../../neon/src/render/event";
	import { MockNode, fireEventWith } from "../../../../../../neon/src/render/host";
	import { NeonEvent } from "../../../../../../neon/src/render/event";
	import { Platform, PlatformContext } from "../../../platform";
	import { Clip } from "../../../../commands/index";
	import { MemoryDisk } from "../../../../model/workspace/testing";
	import { mounted, textsIn } from "../../ui/testing";

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	function key(k: string): NeonEvent {
		return { ...neonEvent("keydown"), key: k };
	}

	test "quick open starts on the open and recent files, finds the others as typed, and a pick gives the key and the line typed" {
		const fake = new MemoryDisk();
		for (const k of ["src/a.ms", "src/b.ms", "c.ms"]) { fake.put(k, "", "1"); }
		const platform: Platform = { disk: fake.disk(), clip: NO_CLIP, fail: (m: string): void => {}, link: null, rootUri: null, processId: null };
		const picked: string[] = [];
		let closed = 0;
		const root = mounted(<PlatformContext value={platform}>
			<QuickOpenPicker
				recent={["c.ms"]}
				current={"src/b.ms"}
				width={1000}
				height={400}
				onPick={(k: string, line: int32 | null, column: int32 | null): void => { picked.push(`${k} ${line ?? -1} ${column ?? -1}`); }}
				onClose={(): void => { closed += 1; }}
			/>
		</PlatformContext>);
		assert textsIn(root).map((t: string): string => t.trimEnd()).join("|") == "b.ms src|c.ms";
		const field = root.children[0].children[0] as MockNode;
		fireEventWith(field, "onChangeText", { ...neonEvent("change"), value: "a.ms:3" });
		flush();
		assert textsIn(root)[0].startsWith("a.ms src");
		fireEventWith(field, "onKeyDown", key("Enter"));
		assert closed == 1 && picked.join("|") == "src/a.ms 3 -1";
		fireEventWith(field, "onKeyDown", key("Escape"));
		assert closed == 2 && picked.length == 1;
	}

	function textOf(r: Row): string {
		let out = "";
		for (const s of r.spans) { out += s.text; }
		return out;
	}

	test "a file row shows the name, then its directory muted, each with its matched characters underlined" {
		const r = fileRow("src/model/tabs.ms", [4, 10, 11], 30);
		assert textOf(r) == "tabs.ms src/model" + " ".repeat(13);
		assert r.spans[0].text == "ta" && r.spans[0].style.textDecorationLine == "underline";
		assert r.spans[1].text == "bs.ms" && r.spans[1].style.textDecorationLine === undefined;
		const underlined = r.spans.filter((s: TextSpan): boolean => s.style.color == MUTED && s.style.textDecorationLine == "underline");
		assert underlined.length == 1 && underlined[0].text == "m";
	}

	test "a file at the root has no directory, and a narrow row cuts the name" {
		assert textOf(fileRow("build.ms", [], 10)) == "build.ms  ";
		assert textOf(fileRow("averyveryverylongname.ms", [], 8)) == "averyve…";
	}

	test "the switcher is as wide as its longest path, at least as wide as the picker" {
		assert switcherColumns(["a/b.ms", "c.ms"]) == 30 && switcherColumns(["x".repeat(40)]) == 41;
		assert switcherColumns(["x".repeat(100)]) == 80;
	}

	test "the quick open list is as wide as the window allows, up to its limit, and never negative" {
		assert quickOpenColumns(1000, 10, 6) == 80;
		assert quickOpenColumns(212, 10, 6) == 20;
		assert quickOpenColumns(8, 10, 6) == 0;
	}
}
