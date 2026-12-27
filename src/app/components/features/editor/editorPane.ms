import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor, accessor, createSignal, untrack } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect } from "../../../../../../neon/src/core/effect";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { PixelRatio } from "../../../../../../neon/src/api/pixelRatio";
import { TextInputHandle, View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { Editor } from "../../../../model/core/editor";
import { Edit } from "../../../../model/core/document";
import { primaryRange, span } from "../../../../model/core/selection";
import { acceptLater } from "../../../../model/core/lateEdits";
import { Place } from "../../../../model/assist/references";
import { Workspace, noWorkspace } from "../../../../model/workspace/workspace";
import { Expander } from "../../../../model/navigation/expand";
import { Folds } from "../../../../model/navigation/folds";
import { Clip } from "../../../../commands/index";
import { Syntax } from "../../../../syntax/syntax";
import { fenceHighlighter } from "../../../../syntax/fences";
import { Session } from "../../../../lsp/session";
import { rowHolding } from "../../../../view/frame";
import { Cover, coverIn } from "../../../../view/pointer";
import { Box, NO_BOX } from "../../ui/overlay";
import { useGrid } from "../../ui/grid";
import { useKeys } from "../../../keys";
import { CompletionPopup, MenuShown, createCompletionPlace } from "../completion/completionPopup";
import { FindBar } from "../find/findBar";
import { createFinder } from "../find/finder";
import { GoToBar, createGoTo } from "../goto/goToBar";
import { HoverCard } from "../hover/hoverCard";
import { createHover } from "../hover/hoverState";
import { ListPopup, createListPlace } from "../references/listPopup";
import { OutlinePopup } from "../outline/outlinePicker";
import { PalettePopup } from "../palette/palettePicker";
import { RenamePopup } from "../rename/renameField";
import { createSignaturePlace } from "../signature/signatureCard";
import { createAssists } from "./assists";
import { createEditorCommands } from "./editorCommands";
import { createEditorPointer } from "./editorPointer";
import { createEditorTicks } from "./editorTicks";
import { createHistory } from "./history";
import { createNotes } from "./notes";
import { StatusBar } from "./statusBar";
import { Area, Surface } from "./surface";
import { TextArea } from "./textArea";
import { createViewport } from "./viewportState";

function edits(n: int32): string {
	return `${n} edit${n == 1 ? "" : "s"}`;
}

function extensionOf(path: string): string {
	return path.lastIndexOf(".") < 0 ? "" : path.slice(path.lastIndexOf(".") + 1);
}

function given<T>(read: Accessor<T> | null, otherwise: T): Accessor<T> {
	return read === null ? accessor((): T => otherwise) : read as Accessor<T>;
}

function thrown(message: string): void {
	throw new Error(message);
}

// The editor, its file's path and a clipboard; what the pane's window lacks is left out. `save`
// answers null once the text is stored, else why it is not; `focusAsked` asks for the focus each
// time it changes, the text takes it as it is shown unless `quiet`, `reveal` shows the line of an
// offset, and `commanded` is handed what runs a command of the pane by its name.
export interface EditorPaneProps {
	editor: Editor;
	path: Accessor<string>;
	clip: Clip;
	syntax?: Syntax | null;
	save?: ((text: string) => string | null) | null;
	fail?: ((message: string) => void) | null;
	session?: Session | null;
	serverNote?: Accessor<string> | null;
	workspace?: Workspace | null;
	active?: Accessor<boolean> | null;
	focusAsked?: Accessor<int32> | null;
	quiet?: Accessor<boolean> | null;
	reveal?: Accessor<int32> | null;
	onRevealed?: (() => void) | null;
	told?: Accessor<string> | null;
	commanded?: ((run: (command: string) => void) => void) | null;
}

// One open file: its text with the popups over it, the find and go-to bars, and its status line.
export function EditorPane(props: EditorPaneProps): NeonNode {
	const { editor, syntax, session } = props;
	const workspace = props.workspace === null ? noWorkspace() : props.workspace as Workspace;
	const active = given(props.active, true);
	const serverNote = given(props.serverNote, "");
	const asked = given(props.focusAsked, 0 as int32);
	const quiet = given(props.quiet, false);
	const reveal = given(props.reveal, -1 as int32);
	const told = given(props.told, "");
	const doc = editor.doc;
	const ancestors = syntax === null ? null : (syntax as Syntax).ancestors(doc);
	const folds = new Folds(ancestors);
	onCleanup((): void => { folds.dispose(); });
	const ticks = createEditorTicks(editor, folds);
	const notes = createNotes();
	const highlight = fenceHighlighter();
	let text: ViewHandle | null = null;
	const refocus = (): void => {
		if (text !== null) { (text as ViewHandle).focus(); }
	};
	let jump = (from: int32, to: int32): void => {};
	const assists = createAssists(
		editor,
		session,
		notes.tell,
		(p: Place): string | null => workspace.openAt(p.uri, p.line, p.character),
		(from: int32, to: int32): void => { jump(from, to); },
	);
	const { completer, signer, references, actions, outline } = assists;
	const viewport = createViewport(editor, folds, assists.hints, assists.hintsSeen, ticks);
	const [area, setArea] = createSignal<Area>({ width: 0, height: 0 });
	const [findBox, setFindBox] = createSignal<Box>(NO_BOX);
	const surface: Surface = { doc, frame: viewport.frame, grid: useGrid(), area };
	const hover = createHover(session, surface, highlight);
	const history = createHistory(editor, ticks, viewport, (): boolean => outline.shown() || references.shown());
	const finder = createFinder(editor);
	const goTo = createGoTo(editor, folds, ticks, viewport, refocus);
	const commands = createEditorCommands({
		editor,
		keys: useKeys(),
		folds,
		expander: new Expander(ancestors),
		viewport,
		assists,
		hover,
		notes,
		history,
		goTo,
		finder,
		session,
		workspace: props.workspace,
		clip: props.clip,
		save: props.save,
		fail: props.fail === null ? thrown : props.fail as (message: string) => void,
	});
	if (props.commanded !== null) { (props.commanded as (run: (command: string) => void) => void)(commands.run); }
	const completion = createCompletionPlace(completer, assists.completions, ticks.selections, surface, highlight);
	const menuBox = createMemo<Box | null>((): Box | null => {
		const m = completion.menu();
		return m === null ? null : (m as MenuShown).place.box;
	});
	const language = extensionOf(untrack((): string => props.path()));
	const signature = createSignaturePlace(signer, assists.signs, ticks.selections, surface, menuBox, language, highlight);
	const list = createListPlace(references, actions, assists.lists, ticks.selections, surface);
	const pointer = createEditorPointer({
		editor,
		folds,
		viewport,
		surface,
		assists,
		palette: commands.palette,
		hover,
		menu: completion.menu,
		list,
		run: commands.run,
	});

	jump = (from: int32, to: int32): void => {
		const row = viewport.frameNow().rowHolding(editor.selections.primaryRange().head);
		const oneLine = doc.lineOf(from) == doc.lineOf(to);
		editor.select({ ranges: [oneLine ? span(from, to) : span(from, from)], primary: 0 });
		if (row >= 0) { viewport.set({ ...viewport.now(), line: Math.max(0, doc.lineOf(from) - row), sub: 0 }); }
		history.jumped();
		viewport.reveal();
	};

	if (session !== null) {
		const s = session as Session;
		onCleanup(editor.watch((): void => { s.edited(); }));
		onCleanup(s.applying((applied: Edit[], others: int32): string | null => {
			const skipped = acceptLater(editor, applied, doc.version(), "");
			if (skipped > 0) { notes.tell(`left out ${edits(skipped)} from the language server that overlap another`); }
			viewport.reveal();
			return null;
		}));
	}
	createEffect<int32>(
		(prev: int32 | null): int32 => assists.completions(),
		(seen: int32, prev: int32 | null): Cleanup | null => {
			if (completer.shown()) { hover.hide(); }
			return null;
		},
	);
	createEffect<int32>(
		(prev: int32 | null): int32 => assists.lists(),
		(seen: int32, prev: int32 | null): Cleanup | null => {
			if (prev !== null) { viewport.reveal(); }
			return null;
		},
	);
	createEffect<int32>(
		(prev: int32 | null): int32 => asked(),
		(ask: int32, prev: int32 | null): Cleanup | null => {
			if (prev !== null) { refocus(); }
			return null;
		},
	);
	createEffect<Cover>(
		(prev: Cover | null): Cover => {
			const { cellWidth, rowHeight } = surface.grid();
			const box = findBox();
			if (cellWidth <= 0 || rowHeight <= 0) { return { rows: 0, column: 0 }; }
			return coverIn(box.x, box.y + box.height, cellWidth, rowHeight, PixelRatio.get());
		},
		(cover: Cover, prev: Cover | null): Cleanup | null => {
			viewport.cover(cover);
			return null;
		},
	);
	createEffect<string>(
		(prev: string | null): string => told(),
		(message: string, prev: string | null): Cleanup | null => {
			if (prev !== null && active()) { notes.tell(message); }
			return null;
		},
	);
	createEffect<int32>(
		(prev: int32 | null): int32 => reveal(),
		(at: int32, prev: int32 | null): Cleanup | null => {
			if (at < 0) { return null; }
			if (props.onRevealed !== null) { (props.onRevealed as () => void)(); }
			history.jumped();
			viewport.center(doc.lineOf(at));
			return null;
		},
	);

	return <Show when={active()}>
		<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}>
			<TextArea
				surface={surface}
				folds={folds}
				syntax={syntax}
				session={session}
				ticks={ticks}
				viewport={viewport}
				assists={assists}
				matching={finder.matching()}
				commands={commands}
				pointer={pointer}
				sized={(a: Area): void => { setArea(a); }}
				attach={(handle: ViewHandle | null): void => { text = handle; }}
				keyUp={workspace.keyUp}
				quiet={quiet()}>
				<HoverCard at={hover.at()} />
				<CompletionPopup completer={completer} seen={assists.completions()} place={completion} />
				<ListPopup doc={doc} references={references} actions={actions} shown={list()} />
				<HoverCard at={signature()} />
			</TextArea>
			<FindBar finder={finder} room={area().width} moved={viewport.revealSelection} closed={refocus} covers={(box: Box): void => { setFindBox(box); }} />
			<GoToBar
				shown={goTo.shown()}
				query={goTo.query()}
				attach={(input: TextInputHandle): void => { input.focus(); }}
				changed={goTo.changed}
				confirmed={goTo.confirmed}
				cancelled={goTo.cancelled}
			/>
			<OutlinePopup
				outline={outline}
				seen={assists.outlines()}
				selections={ticks.selections()}
				viewport={viewport}
				surface={surface}
				confirmed={(): void => {
					const _opened = folds.reveal(editor);
					viewport.center(doc.lineOf(editor.selections.primaryRange().head));
					refocus();
				}}
				closed={refocus}
			/>
			<PalettePopup palette={commands.palette} seen={commands.paletteSeen()} surface={surface} run={commands.run} closed={refocus} />
			<RenamePopup renamer={assists.renamer} seen={assists.renames()} surface={surface} reveal={viewport.reveal} focus={refocus} />
			<StatusBar
				doc={doc}
				path={props.path()}
				ticks={ticks}
				notes={notes}
				goTo={goTo}
				session={session}
				serverNote={serverNote()}
				columns={viewport.columns()}
			/>
		</View>
	</Show>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
	import { MockNode, fireEventWith } from "../../../../../../neon/src/render/host";
	import { Document } from "../../../../model/core/document";
	import { noWorkspace } from "../../../../model/workspace/workspace";
	import { Style } from "../../../../../../neon/src/render/style";
	import { CARET } from "../../../theme";
	import { HostWrites, mounted, mountedOn, textsIn, writeCountingHost } from "../../ui/testing";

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

	function carets(n: MockNode): MockNode[] {
		const out: MockNode[] = n.style !== null && (n.style as Style).backgroundColor == CARET ? [n] : [];
		for (const c of n.children) { for (const k of carets(c)) { out.push(k); } }
		return out;
	}

	function keyDown(key: string, text: string, ctrl: boolean): NeonEvent {
		return { ...neonEvent("keydown"), key, text, ctrlKey: ctrl };
	}

	test "the caret shows once laid out and follows a move, and a caret move, a keystroke and a one-line scroll each write only the rows and boxes they change" {
		const lines: string[] = [];
		for (let i = 0; i < 100; i++) { lines.push(`line ${i}`); }
		const editor = new Editor(new Document(lines.join("\n")));
		const writes = new HostWrites();
		const root = mountedOn(writeCountingHost(writes), <EditorPane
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
		const area = handling(root, "onLayout") as MockNode;
		fireEventWith(area, "onLayout", { ...neonEvent("layout"), width: 400, height: 200 });
		flush();
		assert textsIn(root).includes("line 9") && !textsIn(root).includes("line 10");
		const step = (e: NeonEvent): HostWrites => {
			const d = new HostWrites();
			d.spans = -writes.spans;
			d.styles = -writes.styles;
			d.nodes = -writes.nodes;
			fireEventWith(area, "onKeyDown", e);
			flush();
			d.spans += writes.spans;
			d.styles += writes.styles;
			d.nodes += writes.nodes;
			return d;
		};
		const caretAt = (left: float64): boolean => {
			const found = carets(root);
			return found.length == 1 && (found[0].style as Style).opacity == 1 && (found[0].style as Style).left == left;
		};
		assert caretAt(60);
		const moved = step(keyDown("ArrowRight", "", false));
		assert moved.spans == 1 && moved.styles == 1 && moved.nodes == 0 && caretAt(70);
		const typed = step(keyDown("x", "x", false));
		assert typed.spans == 2 && typed.styles == 1 && typed.nodes == 0;
		const scrolled = step(keyDown("ArrowDown", "", true));
		assert scrolled.spans == 2 && scrolled.styles == 2 && scrolled.nodes <= 10;
		assert editor.doc.slice(0, 7) == "lxine 0" && textsIn(root).includes("line 10");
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
