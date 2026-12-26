import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { View } from "../../../../../../neon/src/components/primitives";
import { Document } from "../../../../model/core/document";
import { Session } from "../../../../lsp/session";
import { caretPlace, filePart, serverPart, statusLine } from "../../../../view/status";
import { useLook } from "../../../theme";
import { keepFocus } from "../../ui/backdrop";
import { useGrid } from "../../ui/grid";
import { createTick } from "../../ui/tracked";
import { LineRow, Row } from "../../content/lineRow";
import { GoTo } from "../goto/goToBar";
import { EditorTicks } from "./editorTicks";
import { Notes } from "./notes";

const NO_SESSION = (changed: () => void): () => void => (): void => {};

// The line under the editor: the file, its notes and its server on the left, or where go-to-line
// goes while it is open; the cursor's place on the right.
export function StatusBar(props: {
	doc: Document;
	path: Accessor<string>;
	ticks: EditorTicks;
	notes: Notes;
	goTo: GoTo;
	session: Session | null;
	serverNote: Accessor<string>;
	columns: Accessor<int32>;
}): NeonNode {
	const { doc, ticks, notes, goTo, session } = props;
	const grid = useGrid();
	const look = useLook();
	const heard = createTick(session === null ? NO_SESSION : (changed: () => void): () => void => (session as Session).watch(changed));
	const server = createMemo<string>((): string => {
		heard();
		ticks.version();
		if (session === null) { return serverPart(false, props.serverNote(), 0, 0, ""); }
		const s = session as Session;
		const t = s.diagnostics.tally();
		return serverPart(true, "", t.errors, t.warnings, s.status());
	});
	const place = createMemo<string>((): string => {
		ticks.version();
		return caretPlace(doc, ticks.selections());
	});
	const row = createMemo<Row>((): Row => {
		const help = goTo.help();
		const left = help !== null
			? ` ${help as string}`
			: filePart(props.path(), ticks.dirty(), notes.loud(), notes.saved()) + server();
		const right = `${place()} `;
		const loud = help === null && notes.loud() !== null;
		return { spans: [{ text: statusLine(left, right, props.columns()), style: { color: loud ? look.caret : look.muted } }] };
	});
	return <View style={{ height: grid().rowHeight, backgroundColor: look.panel }} onPointerDown={keepFocus}>
		<LineRow row={row()} />
	</View>;
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Editor } from "../../../../model/core/editor";
	import { single } from "../../../../model/core/selection";
	import { Folds } from "../../../../model/navigation/folds";
	import { insertText } from "../../../../commands/index";
	import { mounted, textsIn } from "../../ui/testing";
	import { GoTo } from "../goto/goToBar";
	import { createEditorTicks } from "./editorTicks";
	import { createNotes } from "./notes";

	test "the status shows the file, its unsaved dot and its notes, and the cursor's place on the right" {
		const editor = new Editor(new Document("ab\ncd\n"));
		const folds = new Folds(null);
		const goTo: GoTo = {
			shown: accessor((): boolean => false),
			query: accessor((): string => ""),
			help: accessor((): string | null => null),
			open: (): void => {},
			changed: (text: string): void => {},
			confirmed: (): void => {},
			cancelled: (): void => {},
		};
		const notes = createRoot<Notes>((d: () => void): Notes => createNotes());
		const ticks = createRoot<EditorTicks>((d: () => void): EditorTicks => createEditorTicks(editor, folds));
		const root = mounted(<StatusBar
			doc={editor.doc}
			path={"a.ms"}
			ticks={ticks}
			notes={notes}
			goTo={goTo}
			session={null}
			serverNote={"no server for .ms"}
			columns={80}
		/>);
		const status = (): string => textsIn(root)[0];
		assert status().startsWith(" a.ms · no server for .ms") && status().endsWith("1:1 ");
		editor.select(single(4));
		insertText(editor, "x");
		notes.tell("formatted");
		flush();
		assert status().startsWith(" a.ms ● · formatted") && status().endsWith("2:3 ");
	}
}
