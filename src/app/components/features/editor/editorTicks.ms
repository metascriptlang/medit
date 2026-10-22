import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { Editor } from "../../../../model/core/editor";
import { Selections, sameSelections } from "../../../../model/core/selection";
import { Folds } from "../../../../model/navigation/folds";
import { Fold } from "../../../../model/navigation/foldQueries";
import { createTick } from "../../ui/tracked";

// The editor's state as computations read it: each changes only when its own part does, so a
// caret move reaches no reader of the text and an edit no reader of the folds alone.
export interface EditorTicks {
	version: Accessor<int32>;
	selections: Accessor<Selections>;
	folds: Accessor<Fold[]>;
	dirty: Accessor<boolean>;
}

export function createEditorTicks(editor: Editor, folds: Folds): EditorTicks {
	const doc = editor.doc;
	const edits = createTick((changed: () => void): () => void => editor.watch(changed));
	const folding = createTick((changed: () => void): () => void => folds.watch(changed));
	const version = createMemo<int32>((): int32 => {
		edits();
		return doc.version();
	});
	return {
		version,
		selections: createMemo<Selections>((): Selections => {
			edits();
			return editor.selections;
		}, { equals: (a: Selections, b: Selections): boolean => a.sameSelections(b) }),
		folds: createMemo<Fold[]>((): Fold[] => {
			version();
			folding();
			return folds.shown(doc);
		}),
		dirty: createMemo<boolean>((): boolean => {
			edits();
			return editor.isDirty();
		}),
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { createEffect } from "../../../../../../neon/src/core/effect";
	import { Cleanup } from "../../../../../../neon/src/core/types";
	import { Document } from "../../../../model/core/document";
	import { single } from "../../../../model/core/selection";
	import { insertText } from "../../../../commands/index";

	test "a caret move reaches the selections alone, an edit the version and the dirty mark" {
		const editor = new Editor(new Document("ab\ncd\n"));
		const folds = new Folds(null);
		const runs: int32[] = [0, 0, 0];
		createRoot<int32>((d: () => void): int32 => {
			const ticks = createEditorTicks(editor, folds);
			createEffect<int32>((p: int32 | null): int32 => ticks.version(), (v: int32, p: int32 | null): Cleanup | null => {
				runs[0] += 1;
				return null;
			});
			createEffect<Selections>((p: Selections | null): Selections => ticks.selections(), (v: Selections, p: Selections | null): Cleanup | null => {
				runs[1] += 1;
				return null;
			});
			createEffect<boolean>((p: boolean | null): boolean => ticks.dirty(), (v: boolean, p: boolean | null): Cleanup | null => {
				runs[2] += 1;
				return null;
			});
			return 0;
		});
		flush();
		editor.select(single(4));
		flush();
		assert runs[0] == 1 && runs[1] == 2 && runs[2] == 1;
		editor.select(single(4));
		flush();
		assert runs[1] == 2;
		insertText(editor, "x");
		flush();
		assert runs[0] == 2 && runs[2] == 2;
	}
}
