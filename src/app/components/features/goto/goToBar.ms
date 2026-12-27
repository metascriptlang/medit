import { onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../../neon/src/render/event";
import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { Editor } from "../../../../model/core/editor";
import { primaryRange, single } from "../../../../model/core/selection";
import { Folds } from "../../../../model/navigation/folds";
import { LineTarget, lineTarget, targetLine, targetOffset } from "../../../../model/navigation/goto";
import { goToHelp } from "../../../../view/status";
import { EditorTicks } from "../editor/editorTicks";
import { ViewportState } from "../editor/viewportState";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { TextInputHandle, View } from "../../../../../../neon/src/components/primitives";
import { useLook } from "../../../theme";
import { Backdrop } from "../../ui/backdrop";
import { Field } from "../../ui/field";

// Going to a line: the editor centres each target typed, the status line says where it goes, and a
// cancel puts the editor back where it was.
export interface GoTo {
	shown: Accessor<boolean>;
	query: Accessor<string>;
	help: Accessor<string | null>;
	open: () => void;
	changed: (text: string) => void;
	confirmed: () => void;
	cancelled: () => void;
}

export function createGoTo(editor: Editor, folds: Folds, ticks: EditorTicks, viewport: ViewportState, focus: () => void): GoTo {
	const doc = editor.doc;
	const [shown, setShown] = createSignal<boolean>(false);
	const [query, setQuery] = createSignal<string>("");
	let back: (() => void) | null = null;
	let text = "";
	const target = (typed: string): LineTarget | null => lineTarget(typed, doc.lineOf(editor.selections.primaryRange().head) + 1);
	const close = (): void => {
		back = null;
		text = "";
		setQuery("");
		setShown(false);
		focus();
	};
	return {
		shown,
		query,
		help: createMemo<string | null>((): string | null => {
			ticks.version();
			const selections = ticks.selections();
			if (!shown()) { return null; }
			return goToHelp(doc, selections, lineTarget(query(), doc.lineOf(selections.primaryRange().head) + 1));
		}),
		open: (): void => {
			back = viewport.wayBack();
			setShown(true);
		},
		changed: (typed: string): void => {
			text = typed;
			setQuery(typed);
			const t = target(typed);
			if (t !== null) { viewport.center(doc.targetLine(t as LineTarget)); }
		},
		confirmed: (): void => {
			const t = target(text);
			close();
			if (t !== null) {
				const at = doc.targetOffset(t as LineTarget);
				editor.select(single(at));
				const _opened = folds.reveal(editor);
				viewport.center(doc.lineOf(at));
			}
			viewport.reveal();
		},
		cancelled: (): void => {
			if (back !== null) { (back as () => void)(); }
			close();
		},
	};
}

export function GoToBar(props: {
	shown: Accessor<boolean>;
	query: Accessor<string>;
	attach: (input: TextInputHandle) => void;
	changed: (text: string) => void;
	confirmed: () => void;
	cancelled: () => void;
}): NeonNode {
	const look = useLook();
	const key = (e: NeonEvent): void => {
		match (e.key) {
			"Escape" => { props.cancelled(); }
			"Enter" => { props.confirmed(); }
			_ => { return; }
		}
		e.stopPropagation();
	};
	return <Show when={props.shown()}>
		<View
			style={{
				position: "absolute",
				top: 0,
				right: look.padding * 2,
				width: 200,
				padding: 6,
				backgroundColor: look.panel,
			}}>
			<Backdrop />
			<Field
				value={props.query()}
				placeholder="line:character"
				ref={(input: TextInputHandle): void => { onSettled((): Cleanup | null => { props.attach(input); return null; }); }}
				onChangeText={props.changed}
				onKeyDown={key}
			/>
		</View>
	</Show>;
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Document } from "../../../../model/core/document";
	import { InlayHints } from "../../../../model/assist/inlays";
	import { inlayProvider, timers } from "../../../../lsp/providers";
	import { createEditorTicks } from "../editor/editorTicks";
	import { createViewport } from "../editor/viewportState";

	test "a typed line centres the editor and the status says where it goes; a cancel goes back" {
		const lines: string[] = [];
		for (let i = 0; i < 100; i++) { lines.push(`line ${i}`); }
		const editor = new Editor(new Document(lines.join("
")));
		const folds = new Folds(null);
		let focused = 0;
		const [go, viewport] = createRoot<[GoTo, ViewportState]>((d: () => void): [GoTo, ViewportState] => {
			const ticks = createEditorTicks(editor, folds);
			const hints = new InlayHints(editor.doc, inlayProvider(null, timers()), (m: string): void => {}, (): void => {});
			const v = createViewport(editor, folds, hints, accessor((): int32 => 0), ticks);
			return [createGoTo(editor, folds, ticks, v, (): void => { focused += 1; }), v];
		});
		viewport.resize({ columns: 40, rows: 10 });
		go.open();
		go.changed("60");
		flush();
		assert go.shown() && viewport.now().line == 54 && (go.help() as string) == "Go to line 60";
		go.cancelled();
		flush();
		assert !go.shown() && go.help() === null && viewport.now().line == 0 && focused == 1;
		viewport.scroll(20);
		go.open();
		go.changed("60");
		new Editor(editor.doc).replaceSelections("new\nnew\n");
		go.cancelled();
		assert viewport.now().line == 22;
		assert editor.undo();
		go.open();
		go.changed("60");
		go.confirmed();
		assert editor.doc.lineOf(editor.selections.primaryRange().head) == 59 && viewport.now().line == 54;
	}
}
