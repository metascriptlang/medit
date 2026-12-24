import { createEffect } from "../../../../../../neon/src/core/effect";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Editor } from "../../../../model/core/editor";
import { Bias } from "../../../../model/core/document";
import { primaryRange, single } from "../../../../model/core/selection";
import { NavHistory, Spot } from "../../../../model/navigation/history";
import { EditorTicks } from "./editorTicks";
import { ViewportState } from "./viewportState";

// Where the cursor has been, for going back and onward. A move is recorded once it has settled,
// unless a list of symbols or places is moving the cursor to preview them.
export interface History {
	jumped: () => void;
	navigate: (back: boolean) => boolean;
}

export function createHistory(editor: Editor, ticks: EditorTicks, viewport: ViewportState, listing: () => boolean): History {
	const doc = editor.doc;
	const history = new NavHistory(doc);
	onCleanup((): void => { history.dispose(); });
	let seenAt = editor.selections.primaryRange().head;
	let seenVersion = doc.version();
	let seenTop = 0;
	let jumping = false;
	createEffect<Spot>(
		(prev: Spot | null): Spot => {
			ticks.version();
			return { at: ticks.selections().primaryRange().head, top: viewport.view().line };
		},
		(now: Spot, prev: Spot | null): Cleanup | null => {
			if (listing()) { return null; }
			const was = doc.offsetSince(seenVersion, seenAt, Bias.Left);
			if (was !== null) { history.moved({ at: was as int32, top: seenTop }, now.at, jumping); }
			jumping = false;
			seenAt = now.at;
			seenVersion = doc.version();
			seenTop = now.top;
			return null;
		},
	);
	return {
		jumped: (): void => { jumping = true; },
		navigate: (back: boolean): boolean => {
			const here: Spot = { at: editor.selections.primaryRange().head, top: viewport.now().line };
			const to = back ? history.back(here) : history.onward(here);
			if (to === null) { return false; }
			const s = to as Spot;
			editor.select(single(s.at));
			viewport.set({ ...viewport.now(), line: Math.min(s.top, doc.lineCount() - 1), sub: 0 });
			seenAt = s.at;
			seenVersion = doc.version();
			viewport.reveal();
			return true;
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Document } from "../../../../model/core/document";
	import { Folds } from "../../../../model/navigation/folds";
	import { InlayHints } from "../../../../model/assist/inlays";
	import { inlayProvider, timers } from "../../../../lsp/providers";
	import { createEditorTicks } from "./editorTicks";
	import { createViewport } from "./viewportState";

	test "a jump is recorded once it settles and going back returns to where it started, not while listing" {
		const lines: string[] = [];
		for (let i = 0; i < 100; i++) { lines.push(`line ${i}`); }
		const editor = new Editor(new Document(lines.join("\n")));
		let listing = false;
		const [history, viewport] = createRoot<[History, ViewportState]>((d: () => void): [History, ViewportState] => {
			const folds = new Folds(null);
			const ticks = createEditorTicks(editor, folds);
			const hints = new InlayHints(editor.doc, inlayProvider(null, timers()), (m: string): void => {}, (): void => {});
			const v = createViewport(editor, folds, hints, accessor((): int32 => 0), ticks);
			return [createHistory(editor, ticks, v, (): boolean => listing), v];
		});
		viewport.resize({ columns: 40, rows: 10 });
		flush();
		history.jumped();
		editor.select(single(editor.doc.lineStart(80)));
		viewport.reveal();
		flush();
		assert history.navigate(true) && editor.selections.primaryRange().head == 0;
		flush();
		assert viewport.now().line == 0 && !history.navigate(true);
		listing = true;
		editor.select(single(editor.doc.lineStart(50)));
		flush();
		listing = false;
		editor.select(single(0));
		flush();
		assert !history.navigate(true);
	}
}
