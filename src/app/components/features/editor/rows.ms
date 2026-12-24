import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor, accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { Repeat } from "../../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../../neon/src/components/primitives";
import { Document } from "../../../../model/core/document";
import { Folds, Toggle } from "../../../../model/navigation/folds";
import { Mark, Piece, samePieces } from "../../../../view/wrap";
import { Tone } from "../../../../view/tone";
import { Frame, GutterCell, gutterCell, gutterWidth, textPieces } from "../../../../view/frame";
import { useLook } from "../../../theme";
import { useGrid } from "../../ui/grid";
import { LineRow } from "../../content/lineRow";
import { gutterRow, textRow } from "./paint";

const NO_PIECES: Vec<Piece> = [];

// Row `index` of the frame's numbering, or -1 once the frame no longer shows it.
function slotOf(f: Frame, index: number): int32 {
	const k = (index as int32) - f.origin;
	return k >= 0 && k < (f.rows.length as int32) ? k : -1;
}

// The frame's text, a row per visual row. A row is numbered across scrolls and keeps its text
// node, which is handed new pieces only when they differ from the ones it shows.
export function TextRows(props: {
	doc: Document;
	frame: Accessor<Frame>;
	tones: Accessor<Tone[]>;
	marks: Accessor<Mark[]>;
}): NeonNode {
	const doc = props.doc;
	const look = useLook();
	return <View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}>
		{Repeat({
			count: accessor((): number => props.frame().rows.length as number),
			from: accessor((): number => props.frame().origin as number),
			children: (index: number): NeonNode => {
				const pieces = createMemo<Vec<Piece>>((): Vec<Piece> => {
					const f = props.frame();
					const k = slotOf(f, index);
					return k < 0 ? NO_PIECES : textPieces(doc, f, k, props.tones(), props.marks());
				}, { equals: (a: Vec<Piece>, b: Vec<Piece>): boolean => samePieces(a, b) });
				return <LineRow row={textRow(look, pieces())} />;
			},
		})}
	</View>;
}

// The line numbers beside the text, the cursor's line brighter, with a fold toggle on each line
// that folds while the pointer is over the gutter or the cursor is on that line.
export function GutterRows(props: {
	doc: Document;
	folds: Folds;
	frame: Accessor<Frame>;
	current: Accessor<int32>;
	offered: Accessor<boolean>;
}): NeonNode {
	const { doc, folds } = props;
	const grid = useGrid();
	const look = useLook();
	const toggleAt = (line: int32, offered: boolean): Toggle => folds.toggleAt(doc, line, offered);
	const columns = createMemo<int32>((): int32 => {
		props.frame();
		return gutterWidth(doc.lineCount());
	});
	return <View style={{ width: columns() * grid().cellWidth }}>
		{Repeat({
			count: accessor((): number => props.frame().rows.length as number),
			from: accessor((): number => props.frame().origin as number),
			children: (index: number): NeonNode => {
				const cell = createMemo<GutterCell>((): GutterCell => {
					const f = props.frame();
					const k = slotOf(f, index);
					if (k < 0) { return { text: "", current: false }; }
					return gutterCell(doc, f, k, props.current(), props.offered(), toggleAt);
				}, { equals: (a: GutterCell, b: GutterCell): boolean => a.text == b.text && a.current == b.current });
				return <LineRow row={gutterRow(look, cell().text, cell().current)} />;
			},
		})}
	</View>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { createSignal } from "../../../../../../neon/src/core/signal";
	import { Inlay } from "../../../../model/assist/inlays";
	import { mockHost } from "../../../../../../neon/src/render/host";
	import { Style } from "../../../../../../neon/src/render/style";
	import { Viewport } from "../../../../view/viewport";
	import { framed, originAfter } from "../../../../view/frame";
	import { HostWrites, mountedOn, textsIn, writeCountingHost } from "../../ui/testing";

	function lines(n: int32): string {
		const out: string[] = [];
		for (let i = 0; i < n; i++) { out.push(`line ${i}`); }
		return out.join("\n");
	}

	function frameAt(doc: Document, line: int32, prev: Frame | null): Frame {
		const view: Viewport = { line, sub: 0, left: 0, rows: 5, cols: 40, pending: 0 };
		const rows = framed(doc, view, 0, (l: int32): Inlay[] => []);
		return { view, rows, inlays: [], folds: [], origin: originAfter(prev, rows) };
	}

	test "a one-row scroll hands text to the one row it brings in, and a cursor line change to two numbers" {
		const doc = new Document(lines(50));
		const [frame, setFrame] = createSignal<Frame>(frameAt(doc, 0, null));
		const [current, setCurrent] = createSignal<int32>(0);
		const writes = new HostWrites();
		const root = mountedOn(writeCountingHost(writes), <View>
			<GutterRows doc={doc} folds={new Folds(null)} frame={frame()} current={current()} offered={false} />
			<TextRows doc={doc} frame={frame()} tones={[]} marks={[]} />
		</View>);
		assert textsIn(root).length == 10 && textsIn(root)[5] == "line 0" && writes.spans == 10;
		setFrame(frameAt(doc, 1, frame()));
		flush();
		assert textsIn(root)[5] == "line 1" && textsIn(root)[9] == "line 5" && textsIn(root)[0].trim() == "2";
		assert writes.spans == 12;
		setCurrent(1);
		flush();
		assert writes.spans == 13;
		setCurrent(2);
		flush();
		assert writes.spans == 15;
	}

	test "the line numbers take one more cell when an edit gives the document its thousandth line" {
		const doc = new Document(lines(999));
		const [frame, setFrame] = createSignal<Frame>(frameAt(doc, 0, null));
		const root = mountedOn(mockHost(), <GutterRows doc={doc} folds={new Folds(null)} frame={frame()} current={0} offered={false} />);
		const width = (): float64 => (root.children[0].style as Style).width as float64;
		assert width() == 60;
		const _e = doc.splice({ from: 0, to: 0, text: "\n" });
		setFrame(frameAt(doc, 0, frame()));
		flush();
		assert width() == 70;
	}
}
