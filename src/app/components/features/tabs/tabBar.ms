import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { View } from "../../../../../../neon/src/components/primitives";
import { TabCell, TabEntry, TabHit, stripLeft, tabAt, tabCells } from "../../../../view/tabStrip";
import { BACKGROUND, FOREGROUND, MUTED, PANEL } from "../../../theme";
import { LineRow, Row, sameRow } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";
import { columnsIn, useGrid } from "../../ui/grid";

const DIRTY = "●";
const CLOSE = "×";

export struct Strip {
	cells: TabCell[];
	left: int32;
}

export function stripOf(entries: TabEntry[], active: int32, left: int32, width: int32): Strip {
	const cells = tabCells(entries);
	return { cells, left: stripLeft(cells, active, left, width) };
}

export function tabRow(strip: Strip, entries: TabEntry[], active: int32, width: int32): Row {
	const spans: TextSpan[] = [];
	let used = 0;
	for (const c of strip.cells) {
		if (c.to <= strip.left) { continue; }
		if (c.from >= strip.left + width) { break; }
		const on = c.index == active;
		const back = on ? BACKGROUND : PANEL;
		const mark = entries[c.index].dirty ? DIRTY : CLOSE;
		const parts: TextSpan[] = [
			{ text: ` ${c.title}`, style: { color: on ? FOREGROUND : MUTED, backgroundColor: back } },
		];
		if (c.detail.byteLength > 0) { parts.push({ text: ` ${c.detail}`, style: { color: MUTED, backgroundColor: back } }); }
		parts.push({ text: ` ${mark} `, style: { color: on || entries[c.index].dirty ? FOREGROUND : MUTED, backgroundColor: back } });
		let skip = Math.max(0, strip.left - c.from);
		for (const p of parts) {
			const cells = cellsOf(p.text);
			if (skip >= cells) {
				skip -= cells;
				continue;
			}
			let text = p.text;
			if (skip > 0) {
				text = text.slice(skip);
				skip = 0;
			}
			text = clipped(text, width - used);
			if (text.byteLength == 0) { break; }
			spans.push({ text, style: p.style });
			used += cellsOf(text);
		}
	}
	if (used < width) { spans.push({ text: " ".repeat(width - used), style: { backgroundColor: PANEL } }); }
	return { spans };
}

export function hitIn(strip: Strip, column: int32): TabHit | null {
	return tabAt(strip.cells, column + strip.left);
}

export interface Tab {
	path: string;
	dirty: Accessor<boolean>;
}

function sameEntries(a: TabEntry[], b: TabEntry[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < a.length; i++) {
		if (a[i].path != b[i].path || a[i].dirty != b[i].dirty) { return false; }
	}
	return true;
}

// The open tabs in one row as wide as the bar, scrolled to keep the active tab in view. A click
// on a tab activates it and a click on its mark closes it; the bar never takes the focus.
export function TabBar(props: {
	tabs: Accessor<Tab[]>;
	active: Accessor<int32>;
	onActivate: (index: int32) => void;
	onClose: (index: int32) => void;
}): NeonNode {
	const grid = useGrid();
	const [width, setWidth] = createSignal<float64>(0);
	const columns = createMemo<int32>((): int32 => columnsIn(width(), grid()));
	const entries = createMemo<TabEntry[]>(
		(): TabEntry[] => props.tabs().map((t: Tab): TabEntry => ({ path: t.path, dirty: t.dirty() })),
		{ equals: sameEntries },
	);
	const strip = createMemo<Strip>((prev: Strip | null): Strip =>
		stripOf(entries(), props.active(), prev === null ? 0 : (prev as Strip).left, columns()));
	const row = createMemo<Row>((): Row => tabRow(strip(), entries(), props.active(), columns()), { equals: sameRow });
	return <View
		style={{ height: grid().rowHeight, backgroundColor: PANEL, pointerEvents: "box-only" }}
		onLayout={(e: NeonEvent): void => { setWidth(e.width); }}
		onPointerDownCapture={(e: NeonEvent): void => {
			e.stopPropagation();
			if (grid().cellWidth <= 0) { return; }
			const found = hitIn(strip(), Math.floor(e.locationX / grid().cellWidth) as int32);
			if (found === null) { return; }
			const h = found as TabHit;
			if (h.close) { props.onClose(h.index); } else { props.onActivate(h.index); }
		}}
	>
		<LineRow row={row()} />
	</View>;
}

when (testBuild) {
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../../neon/src/render/event";
	import { MockNode, fireEventWith } from "../../../../../../neon/src/render/host";
	import { CellGrid } from "../../ui/grid";
	import { TEST_GRID, deliveryCountingHost, mounted, mountedOn, textsIn } from "../../ui/testing";
	import { VoidWindow } from "../../ui/voidWindow";

	test "the row shows each tab's name, a close mark or a dirty dot, and fills the width" {
		const entries: TabEntry[] = [{ path: "src/a.ms", dirty: false }, { path: "src/b.ms", dirty: true }];
		const strip = stripOf(entries, 0, 0, 30);
		const row = tabRow(strip, entries, 0, 30);
		let text = "";
		for (const s of row.spans) { text += s.text; }
		assert text == " a.ms × " + " b.ms ● " + " ".repeat(14);
		assert row.spans[0].style.backgroundColor == BACKGROUND && row.spans[2].style.backgroundColor == PANEL;
	}

	test "a scrolled strip cuts the first tab and keeps the clicked column on its tab" {
		const entries: TabEntry[] = [{ path: "aaaa.ms", dirty: false }, { path: "bbbb.ms", dirty: false }];
		const strip = stripOf(entries, 1, 0, 15);
		assert strip.left == 7;
		const row = tabRow(strip, entries, 1, 15);
		let text = "";
		for (const s of row.spans) { text += s.text; }
		assert text == "s × " + " bbbb.ms × ";
		assert (hitIn(strip, 0) as TabHit).index == 0 && (hitIn(strip, 4) as TabHit).index == 1;
		assert (hitIn(strip, 13) as TabHit).close && !(hitIn(strip, 12) as TabHit).close;
	}

	test "the bar shows the tabs, a dirty mark follows its tab, and clicks activate or close by column" {
		const [dirty, setDirty] = createSignal<boolean>(false);
		const [active, setActive] = createSignal<int32>(0);
		const tabs: Tab[] = [{ path: "src/a.ms", dirty }, { path: "src/b.ms", dirty: accessor((): boolean => false) }];
		const picked: string[] = [];
		const root = mounted(<TabBar
			tabs={tabs}
			active={active()}
			onActivate={(i: int32): void => { picked.push(`activate ${i}`); }}
			onClose={(i: int32): void => { picked.push(`close ${i}`); }}
		/>);
		const bar = root.children[0] as MockNode;
		const layout: NeonEvent = { ...neonEvent("layout"), width: 200 };
		fireEventWith(bar, "onLayout", layout);
		flush();
		assert textsIn(root)[0].startsWith(" a.ms × " + " b.ms × ");
		setDirty(true);
		flush();
		assert textsIn(root)[0].startsWith(" a.ms ● " + " b.ms × ");
		const at = (column: int32): NeonEvent => ({ ...neonEvent("pointerdown"), locationX: column * TEST_GRID.cellWidth + 1 });
		fireEventWith(bar, "onPointerDownCapture", at(9));
		fireEventWith(bar, "onPointerDownCapture", at(14));
		fireEventWith(bar, "onPointerDownCapture", at(40));
		assert picked.join(",") == "activate 1,close 1";
		setActive(1);
		flush();
		assert textsIn(root)[0].startsWith(" a.ms ● " + " b.ms × ");
	}

	test "a press takes the tab drawn under it, and its mark, in a bar that stands away from the window's edge" {
		const edge = 40;
		let cell = 0.0;
		const CellReader = (): NeonNode => {
			const grid = useGrid();
			return <View style={{ width: grid().cellWidth }} onLayout={(e: NeonEvent): void => { cell = e.width; }} />;
		};
		const clean = accessor((): boolean => false);
		const picked: string[] = [];
		const window = new VoidWindow(<View style={{ flexGrow: 1, paddingLeft: edge }}>
			<CellGrid>
				<TabBar
					tabs={[{ path: "a.ms", dirty: clean }, { path: "b.ms", dirty: clean }]}
					active={0}
					onActivate={(i: int32): void => { picked.push(`activate ${i}`); }}
					onClose={(i: int32): void => { picked.push(`close ${i}`); }}
				/>
				<CellReader />
			</CellGrid>
		</View>);
		for (const column of [0, 5, 6, 8, 14]) { window.click(edge + (column + 0.5) * cell, 5); }
		assert picked.join(",") == "activate 0,activate 0,close 0,activate 1,close 1", picked.join(",");
	}

	test "a keystroke that leaves every dirty mark as it was builds no new tab row" {
		const counter: int32[] = [0];
		const [edits, setEdits] = createSignal<int32>(0);
		const dirty = createMemo<boolean>((): boolean => edits() > 0);
		const tabs: Tab[] = [{ path: "a.ms", dirty }];
		const root = mountedOn(deliveryCountingHost(counter), <TabBar tabs={tabs} active={0} onActivate={(i: int32): void => {}} onClose={(i: int32): void => {}} />);
		fireEventWith(root.children[0] as MockNode, "onLayout", { ...neonEvent("layout"), width: 100 });
		flush();
		const settled = counter[0];
		setEdits(1);
		flush();
		assert counter[0] == settled + 1;
		setEdits(2);
		flush();
		setEdits(3);
		flush();
		assert counter[0] == settled + 1;
	}
}
