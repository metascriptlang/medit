import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect, onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { PixelRatio } from "../../../../../../neon/src/api/pixelRatio";
import { View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { primaryRange } from "../../../../model/core/selection";
import { Folds } from "../../../../model/navigation/folds";
import { Query } from "../../../../model/navigation/find";
import { Syntax } from "../../../../syntax/syntax";
import { Session } from "../../../../lsp/session";
import { Mark } from "../../../../view/wrap";
import { Tone } from "../../../../view/tone";
import { firstOffset, frameTones, lastOffset, marksOf } from "../../../../view/frame";
import { Fit, fitIn } from "../../../../view/pointer";
import { Preedit } from "../../content/preedit";
import { Box, NO_BOX } from "../../ui/overlay";
import { createTick } from "../../ui/tracked";
import { Assists } from "./assists";
import { EditorCommands } from "./editorCommands";
import { EditorPointer } from "./editorPointer";
import { EditorTicks } from "./editorTicks";
import { GutterRows, TextRows } from "./rows";
import { CaretLayer, TextShades, createCaretBoxes } from "./shades";
import { Area, Surface } from "./surface";
import { ViewportState } from "./viewportState";

const NO_SESSION = (changed: () => void): () => void => (): void => {};

// The text with its line numbers, shades and carets, sized to the space it is given; it takes
// keys, typed and composed text and the pointer, and shows `children` over the text.
export function TextArea(props: {
	surface: Surface;
	folds: Folds;
	syntax: Syntax | null;
	session: Session | null;
	ticks: EditorTicks;
	viewport: ViewportState;
	assists: Assists;
	matching: Accessor<Query | null>;
	commands: EditorCommands;
	pointer: EditorPointer;
	sized: (area: Area) => void;
	focusAsked: Accessor<int32>;
	keyUp: (ctrl: boolean) => void;
	children: NeonNode;
}): NeonNode {
	const { surface, syntax, session, ticks, viewport, assists, commands, pointer } = props;
	const doc = surface.doc;
	const [preedit, setPreedit] = createSignal<string>("");
	const heard = createTick(session === null ? NO_SESSION : (changed: () => void): () => void => (session as Session).watch(changed));
	const tones = createMemo<Tone[]>((): Tone[] => frameTones(doc, surface.frame(), syntax));
	const marks = createMemo<Mark[]>((): Mark[] => {
		heard();
		const f = surface.frame();
		if (session === null || f.rows.length == 0) { return []; }
		return marksOf((session as Session).diagnostics.within(doc, f.firstOffset(), f.lastOffset()));
	});
	const carets = createCaretBoxes(surface, ticks);
	const caret = createMemo<Box>((): Box => carets.primary() === null ? NO_BOX : carets.primary() as Box);
	createEffect<Fit | null>(
		(prev: Fit | null): Fit | null => {
			const area = surface.area();
			const grid = surface.grid();
			if (area.width <= 0 || area.height <= 0 || grid.cellWidth <= 0 || grid.rowHeight <= 0) { return null; }
			return fitIn(area.width, area.height, grid.cellWidth, grid.rowHeight, PixelRatio.get());
		},
		(fit: Fit | null, prev: Fit | null): Cleanup | null => {
			if (fit !== null) { viewport.resize(fit as Fit); }
			return null;
		},
	);
	let area: ViewHandle | null = null;
	createEffect<int32>(
		(prev: int32 | null): int32 => props.focusAsked(),
		(asked: int32, prev: int32 | null): Cleanup | null => {
			if (prev !== null && area !== null) { (area as ViewHandle).focus(); }
			return null;
		},
	);
	return <View
		style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0, pointerEvents: "box-only" }}
		focusable
		ref={(handle: ViewHandle): void => {
			area = handle;
			onSettled((): Cleanup | null => {
				handle.focus();
				return (): void => { area = null; };
			});
		}}
		imeRect={{ x: caret().x, y: caret().y, width: surface.grid().cellWidth, height: surface.grid().rowHeight }}
		onLayout={(e: NeonEvent): void => { props.sized({ width: e.width, height: e.height }); }}
		onKeyDown={(e: NeonEvent): void => {
			if (e.isComposing) { return; }
			commands.key({ key: e.key, ctrl: e.ctrlKey, alt: e.altKey, shift: e.shiftKey, meta: e.metaKey }, e.text);
		}}
		onKeyUp={(e: NeonEvent): void => { props.keyUp(e.ctrlKey); }}
		onTextInput={(e: NeonEvent): void => {
			setPreedit("");
			if (e.text != "") { commands.typed(e.text); }
		}}
		onPreedit={(e: NeonEvent): void => { setPreedit(e.text); }}
		onPointerDown={pointer.pressed}
		onPointerMove={pointer.moved}
		onPointerUp={pointer.released}
		onWheel={pointer.wheeled}>
		<TextShades surface={surface} ticks={ticks} occurrences={assists.occurrences} occurrencesSeen={assists.occurrencesSeen()} matching={props.matching()} />
		<View style={{ position: "absolute", left: 0, top: 0, right: 0, bottom: 0, flexDirection: "row", pointerEvents: "none" }}>
			<GutterRows
				doc={doc}
				folds={props.folds}
				frame={surface.frame()}
				current={doc.lineOf(ticks.selections().primaryRange().head)}
				offered={pointer.overGutter()}
			/>
			<TextRows doc={doc} frame={surface.frame()} tones={tones()} marks={marks()} />
		</View>
		<CaretLayer boxes={carets.shown()} />
		<Show when={preedit() != ""}>
			<Preedit text={preedit()} at={caret()} cellWidth={surface.grid().cellWidth} />
		</Show>
		{props.children}
	</View>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
	import { MockNode, fireEventWith } from "../../../../../../neon/src/render/host";
	import { Editor } from "../../../../model/core/editor";
	import { Document } from "../../../../model/core/document";
	import { noWorkspace } from "../../../../model/workspace/workspace";
	import { mounted, textsIn } from "../../ui/testing";
	import { EditorPane } from "./editorPane";

	function handling(n: MockNode, name: string): MockNode | null {
		for (const h of n.events) {
			if (h.name == name) { return n; }
		}
		for (const c of n.children) {
			const found = handling(c, name);
			if (found !== null) { return found; }
		}
		return null;
	}

	test "composed text shows at the caret until it is committed, then it is typed" {
		const editor = new Editor(new Document("ab\n"));
		const root = mounted(<EditorPane
			editor={editor}
			path={"a.txt"}
			syntax={null}
			clip={{ write: (text: string): void => {}, read: (done: (text: string) => void): void => {} }}
			save={(text: string): string | null => null}
			fail={(message: string): void => {}}
			session={null}
			serverNote={""}
			workspace={noWorkspace()}
			active={true}
			focusAsked={0}
			reveal={-1}
			onRevealed={(): void => {}}
			told={""}
		/>);
		const area = handling(root, "onPreedit") as MockNode;
		fireEventWith(area, "onLayout", { ...neonEvent("layout"), width: 400, height: 200 });
		fireEventWith(area, "onPreedit", { ...neonEvent("preedit"), text: "ä" });
		flush();
		assert textsIn(root).includes("ä") && editor.doc.slice(0, 2) == "ab";
		fireEventWith(area, "onTextInput", { ...neonEvent("textinput"), text: "ä" });
		flush();
		assert !textsIn(root).includes("ä") && editor.doc.slice(0, 4) == "äab";
	}
}
