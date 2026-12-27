import { Accessor } from "../../../../../../neon/src/core/signal";
import { Editor } from "../../../../model/core/editor";
import { primaryRange, single } from "../../../../model/core/selection";
import { MenuMove } from "../../../../model/lists/menu";
import { SignatureHelp } from "../../../../model/assist/signatures";
import { Seek } from "../../../../model/assist/references";
import { Diagnostic } from "../../../../model/assist/diagnostics";
import { Expander } from "../../../../model/navigation/expand";
import { Folds } from "../../../../model/navigation/folds";
import { Palette } from "../../../../model/workspace/palette";
import { Workspace, noWorkspace } from "../../../../model/workspace/workspace";
import { KeyPlatform, KeyPress, completionKeymap, defaultKeymap, isModifier, listKeymap, signatureKeymap } from "../../../../input/keymap";
import { Take, routed } from "../../../../input/keyRoute";
import { Clip, Context, commands, insertText } from "../../../../commands/index";
import { workspaceCommands } from "../../../../commands/workspaceCommands";
import { Session } from "../../../../lsp/session";
import { createVersion } from "../../ui/tracked";
import { Finder } from "../find/finder";
import { GoTo } from "../goto/goToBar";
import { Hover } from "../hover/hoverState";
import { paletteOf } from "../palette/palettePicker";
import { Assists } from "./assists";
import { History } from "./history";
import { Notes } from "./notes";
import { ViewportState } from "./viewportState";

const LISTS = 0;

// What the commands of one editor act on. Without a workspace or a save, the commands that need one
// are not there: the palette does not list them and their keys are not taken.
export interface CommandParts {
	editor: Editor;
	keys: KeyPlatform;
	folds: Folds;
	expander: Expander;
	viewport: ViewportState;
	assists: Assists;
	hover: Hover;
	notes: Notes;
	history: History;
	goTo: GoTo;
	finder: Finder;
	session: Session | null;
	workspace: Workspace | null;
	clip: Clip;
	save: ((text: string) => string | null) | null;
	fail: (message: string) => void;
}

// The editor's keys and commands: `key` routes a key press through the open lists, the
// completion menu and signature help ahead of the keymap, and answers whether one of them took it;
// `typed` inserts text as typing does.
export interface EditorCommands {
	run: (name: string) => void;
	key: (key: KeyPress, text: string) => boolean;
	typed: (text: string) => void;
	palette: Palette;
	paletteSeen: Accessor<int32>;
}

function edits(n: int32): string {
	return `${n} edit${n == 1 ? "" : "s"}`;
}

export function createEditorCommands(parts: CommandParts): EditorCommands {
	const { editor, viewport, assists, hover, notes, session } = parts;
	const { completer, signer, occurrences, references, actions, outline } = assists;
	const doc = editor.doc;
	const workspace = parts.workspace === null ? noWorkspace() : parts.workspace as Workspace;
	const table = commands();
	const absent: string[] = [];
	if (parts.workspace === null) {
		for (const name of workspaceCommands().keys()) { absent.push(name); }
	}
	if (parts.save === null) { absent.push("save"); }
	for (const name of absent) { table.delete(name); }
	const keymap = defaultKeymap(absent, parts.keys);
	const listKeys = listKeymap();
	const menuKeys = completionKeymap();
	const signKeys = signatureKeymap(false);
	const signKeysSeveral = signatureKeymap(true);
	const [paletteSeen, paletteChanged] = createVersion();
	const palette = paletteOf(table, keymap, [menuKeys, listKeys, signKeysSeveral], paletteChanged);
	const menuCommands = new Set<string>(menuKeys.commands());
	menuCommands.add("showCompletions");
	const signatureCommands = new Set<string>(signKeysSeveral.commands());
	signatureCommands.add("showSignatureHelp");
	let scrolledOnly = false;
	let visited: Diagnostic | null = null;

	const cx: Context = {
		pageRows: (): int32 => Math.max(1, viewport.now().rows - 1),
		scrollRows: (rows: int32): void => {
			viewport.scroll(rows);
			scrolledOnly = true;
			hover.hide();
			signer.dismiss();
		},
		wrapWidth: viewport.wrapWidth,
		toggleWrap: viewport.toggleWrap,
		clip: {
			write: parts.clip.write,
			read: (done: (text: string) => void): void => {
				parts.clip.read((pasted: string): void => {
					done(pasted);
					viewport.reveal();
				});
			},
		},
		save: (text: string): string | null => {
			const refusal = (parts.save as (text: string) => string | null)(text);
			notes.stored(refusal);
			if (refusal === null && session !== null) { (session as Session).saved(); }
			return refusal;
		},
		findBar: parts.finder.open,
		findAgain: (backwards: boolean): void => {
			parts.finder.again(backwards);
			viewport.revealSelection();
		},
		hover: (): void => { hover.ask(editor.selections.primaryRange().head); },
		goTo: (seek: Seek): void => {
			completer.hide();
			actions.close();
			references.find(seek);
		},
		goToDiagnostic: (forward: boolean): void => {
			const start = editor.selections.primaryRange().start();
			const next = session === null ? null : (session as Session).diagnostics.next(doc, start, forward, visited);
			if (next === null) {
				notes.tell("no diagnostics");
				return;
			}
			const d = next as Diagnostic;
			visited = d;
			editor.select(single(d.from));
			hover.show(d);
		},
		showCompletions: (): void => { completer.update(null); },
		completionMenu: (move: MenuMove): void => { completer.move(move); },
		confirmCompletion: (replace: boolean | null): void => {
			const skipped = completer.confirm(replace);
			if (skipped === null) { return; }
			if ((skipped as int32) > 0) { notes.tell(`left out ${edits(skipped as int32)} the completion brought that overlap it`); }
			signer.invoke();
		},
		hideCompletions: (): void => { completer.hide(); },
		showSignatureHelp: (): void => { signer.invoke(); },
		cycleSignature: (forward: boolean): void => { signer.cycle(forward); },
		hideSignatureHelp: (): void => { signer.dismiss(); },
		format: (selections: boolean): void => { assists.formatter.run(selections); },
		rename: (): void => { assists.renamer.start(); },
		findReferences: (): void => {
			completer.hide();
			actions.close();
			references.find(Seek.References);
		},
		moveList: (move: MenuMove): void => {
			if (actions.shown()) { actions.move(move); }
			else { references.move(move); }
		},
		confirmList: (): void => {
			if (actions.shown()) { actions.confirm(); }
			else { references.confirm(); }
		},
		hideList: (): void => {
			actions.close();
			references.dismiss();
		},
		codeActions: (): void => {
			completer.hide();
			references.close();
			actions.toggle();
		},
		toggleInlayHints: (): void => { assists.hints.toggle(); },
		outline: (): void => {
			completer.hide();
			references.close();
			actions.close();
			outline.open();
		},
		palette: (): void => {
			completer.hide();
			references.close();
			actions.close();
			outline.close();
			palette.open();
		},
		workspace,
		navigate: (back: boolean): void => {
			if (!parts.history.navigate(back)) { workspace.navigate(back); }
		},
		goToLine: parts.goTo.open,
		expander: parts.expander,
		folds: parts.folds,
	};

	const run = (name: string): void => {
		const command = table.get(name);
		if (command === undefined) {
			parts.fail(`the keymap names "${name}", which is no command`);
			return;
		}
		command(editor, cx);
		if (!menuCommands.has(name) && !signatureCommands.has(name)) {
			completer.moved();
			signer.moved(null);
			occurrences.moved();
		}
		if (!scrolledOnly) { viewport.reveal(); }
		scrolledOnly = false;
	};

	const typed = (text: string): void => {
		insertText(editor, text);
		viewport.reveal();
		completer.typed(text);
		signer.moved(text);
		occurrences.moved();
	};

	return {
		run,
		key: (key: KeyPress, text: string): boolean => {
			if (isModifier(key)) { return false; }
			const chording = keymap.pendingChords() != "";
			const signing = !completer.shown() && signer.shown();
			const several = signing && (signer.help as SignatureHelp).signatures.length > 1;
			const r = routed([
				{ keys: listKeys, active: actions.shown() || references.shown() },
				{ keys: menuKeys, active: completer.shown() },
				{ keys: several ? signKeysSeveral : signKeys, active: signing },
			], keymap, key, text);
			if (r.take == Take.Held) { return true; }
			hover.hide();
			notes.quiet();
			if (r.passed.length > 0 && r.passed[0] == LISTS) {
				actions.close();
				references.close();
			}
			if (r.by != LISTS) { outline.close(); }
			if (r.take == Take.Run) { run(r.command); }
			else if (r.take == Take.Insert) { typed(text); }
			return r.take != Take.Nothing || chording || keymap.pendingChords() != "";
		},
		typed,
		palette,
		paletteSeen,
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { accessor } from "../../../../../../neon/src/core/signal";
	import { Document } from "../../../../model/core/document";
	import { noWorkspace } from "../../../../model/workspace/workspace";
	import { Place } from "../../../../model/assist/references";
	import { Severity } from "../../../../model/assist/diagnostics";
	import { SERVES_ALL, initialized, reply } from "../../../../lsp/testing";
	import { fenceHighlighter } from "../../../../syntax/fences";
	import { Grid } from "../../ui/grid";
	import { createFinder } from "../find/finder";
	import { createGoTo } from "../goto/goToBar";
	import { createHover } from "../hover/hoverState";
	import { createAssists } from "./assists";
	import { createEditorTicks } from "./editorTicks";
	import { createHistory } from "./history";
	import { createNotes } from "./notes";
	import { Area, Surface } from "./surface";
	import { createViewport } from "./viewportState";

	class Failures {
		said: string[] = [];
	}

	function partsOf(editor: Editor, failures: Failures, session: Session | null = null): CommandParts {
		const folds = new Folds(null);
		const ticks = createEditorTicks(editor, folds);
		const notes = createNotes();
		const assists = createAssists(editor, session, notes.tell, (p: Place): string | null => null, (from: int32, to: int32): void => {});
		const viewport = createViewport(editor, folds, assists.hints, assists.hintsSeen, ticks);
		const surface: Surface = {
			doc: editor.doc,
			frame: viewport.frame,
			grid: accessor((): Grid => ({ cellWidth: 10, rowHeight: 20 })),
			area: accessor((): Area => ({ width: 400, height: 200 })),
		};
		return {
			editor,
			keys: KeyPlatform.Other,
			folds,
			expander: new Expander(null),
			viewport,
			assists,
			hover: createHover(null, surface, fenceHighlighter()),
			notes,
			history: createHistory(editor, ticks, viewport, (): boolean => false),
			goTo: createGoTo(editor, folds, ticks, viewport, (): void => {}),
			finder: createFinder(editor),
			session,
			workspace: noWorkspace(),
			clip: { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} },
			save: (text: string): string | null => null,
			fail: (message: string): void => { failures.said.push(message); },
		};
	}

	function press(k: string, ctrl: boolean): KeyPress {
		return { key: k, ctrl, alt: false, shift: false, meta: false };
	}

	test "a scroll key leaves the cursor behind, and a typed key is inserted and brought back into view" {
		const lines: string[] = [];
		for (let i = 0; i < 100; i++) { lines.push(`line ${i}`); }
		const editor = new Editor(new Document(lines.join("\n")));
		const failures = new Failures();
		const [parts, run] = createRoot<[CommandParts, EditorCommands]>((d: () => void): [CommandParts, EditorCommands] => {
			const p = partsOf(editor, failures);
			return [p, createEditorCommands(p)];
		});
		parts.viewport.resize({ columns: 40, rows: 10 });
		flush();
		for (let i = 0; i < 5; i++) { run.key(press("ArrowDown", true), ""); }
		flush();
		assert parts.viewport.view().line == 5 && editor.selections.primaryRange().head == 0;
		run.key(press("x", false), "x");
		flush();
		assert parts.viewport.view().line == 0 && editor.doc.slice(0, 2) == "xl";
	}

	test "a command the keymap names but no table holds fails by name, and with no server there is no diagnostic to go to" {
		const editor = new Editor(new Document("a\n"));
		const failures = new Failures();
		const [parts, run] = createRoot<[CommandParts, EditorCommands]>((d: () => void): [CommandParts, EditorCommands] => {
			const p = partsOf(editor, failures);
			return [p, createEditorCommands(p)];
		});
		run.run("noSuchCommand");
		assert failures.said.length == 1 && failures.said[0].includes("noSuchCommand");
		run.run("nextDiagnostic");
		flush();
		assert parts.notes.loud() == "no diagnostics";
	}

	test "the key that closes a tab, held down, is taken and leaves the warning of its first press" {
		const [parts, run] = createRoot<[CommandParts, EditorCommands]>((d: () => void): [CommandParts, EditorCommands] => {
			const p = partsOf(new Editor(new Document("a\n")), new Failures());
			return [p, createEditorCommands(p)];
		});
		const _first = run.key(press("w", true), "");
		parts.notes.tell("unsaved");
		assert run.key({ ...press("w", true), repeat: true }, "");
		flush();
		assert parts.notes.loud() == "unsaved";
		const _again = run.key(press("w", true), "");
		flush();
		assert parts.notes.loud() === null;
	}

	test "a modifier pressed alone leaves an open list, the outline, the hover card and a notice, and the next key closes them" {
		const [server, wire] = initialized(SERVES_ALL);
		const editor = new Editor(new Document("let ab = 1;\nab\nab\n"));
		const session = new Session(server, "server", editor.doc, "file:///a.ms", "metascript", (): string => "", (s: Session): void => {});
		const [parts, run] = createRoot<[CommandParts, EditorCommands]>((d: () => void): [CommandParts, EditorCommands] => {
			const p = partsOf(editor, new Failures(), session);
			return [p, createEditorCommands(p)];
		});
		parts.viewport.resize({ columns: 40, rows: 10 });
		const { references, actions, outline } = parts.assists;
		const at = (line: int32): string => `{"start":{"line":${line},"character":0},"end":{"line":${line},"character":2}}`;
		const popups: Array<[string, string, () => boolean]> = [
			["findReferences", `[{"uri":"file:///a.ms","range":${at(1)}},{"uri":"file:///a.ms","range":${at(2)}}]`, (): boolean => references.shown()],
			["codeActions", "[{\"title\":\"fix\"}]", (): boolean => actions.shown()],
			["outline", `[{"name":"ab","kind":13,"range":${at(0)},"selectionRange":${at(0)}}]`, (): boolean => outline.shown()],
		];
		const lost: string[] = [];
		for (const [command, answer, shown] of popups) {
			run.run(command);
			server.receive(reply(parseInt(wire.last().split("\"id\":")[1]) as int32, answer));
			parts.hover.show({ from: 0, to: 3, severity: Severity.Error, message: "unused", source: "", unnecessary: false, raw: "" });
			parts.notes.tell("told");
			for (const modifier of ["ShiftLeft", "ControlRight", "AltLeft", "MetaRight", "Fn"]) { assert !run.key(press(modifier, false), ""); }
			flush();
			if (!shown()) { lost.push(command); }
			if (parts.hover.at() === null) { lost.push("hover card"); }
			if (parts.notes.loud() === null) { lost.push("notice"); }
			run.key(press("F24", false), "");
			flush();
			assert !shown() && parts.hover.at() === null && parts.notes.loud() === null, command;
		}
		assert lost.join(", ") == "", lost.join(", ");
	}
}
