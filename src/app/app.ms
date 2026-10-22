import { NeonNode } from "../../../neon/src/render/node";
import { NeonEvent } from "../../../neon/src/render/event";
import { Accessor, Setter, accessor, createSignal } from "../../../neon/src/core/signal";
import { onSettled } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { ForKeyedBy, Show } from "../../../neon/src/macros/ui/flow";
import { View, ViewHandle, Void } from "../../../neon/src/components/primitives";
import { Document } from "../model/core/document";
import { Editor } from "../model/core/editor";
import {
	Language,
	blockCommentOf,
	docCommentOf,
	endsWithNewlineOnSave,
	languageOf,
	lineCommentOf,
	trimsOnSave,
} from "../model/core/language";
import { guessIndent } from "../model/editing/indent";
import { EditorConfigFile, editorConfigFor, indentFor } from "../model/editing/editorconfig";
import { Clip } from "../commands/index";
import { MenuMove } from "../model/lists/menu";
import { Tabs } from "../model/workspace/tabs";
import { QuickOpen } from "../model/workspace/quickOpen";
import { ProjectSymbol, ProjectSymbols } from "../model/assist/projectSymbols";
import { Query } from "../model/navigation/find";
import { Hit, ProjectResults } from "../model/workspace/projectSearch";
import { Switcher, SWITCHER_DELAY_MS } from "../model/workspace/switcher";
import { Workspace } from "../model/workspace/workspace";
import { single } from "../model/core/selection";
import { KeyPress, chordOf } from "../input/keymap";
import { TabEntry, TabHit } from "../view/tabStrip";
import { Syntax, covers } from "../syntax/syntax";
import { Link, Session, refusalOf } from "../lsp/session";
import { Connection } from "../lsp/connection";
import { Away, editsIn } from "../lsp/workspaceEdit";
import { acceptLater } from "../model/core/lateEdits";
import { OnDisk, onDisk, reloaded } from "../model/editing/reload";
import { offsetOf } from "../lsp/protocol/position";
import { BACKGROUND, MUTED, PADDING, PANEL } from "./theme";
import { EditorPane } from "./components/features/editor/editorPane";
import { Grid, GridContext, measuredGrid } from "./components/ui/grid";
import { ListWindow } from "./components/ui/listWindow";
import { tracked } from "./components/ui/tracked";
import { Strip, TabBar, hitIn, stripOf, tabRow } from "./components/features/tabs/tabBar";
import { Box, NO_BOX } from "./components/ui/overlay";
import { PICKER_ROWS, Picker, pickerBox } from "./components/ui/picker";
import { LineRow, Row } from "./components/content/lineRow";
import { fileRow, quickOpenColumns, quickOpenRow, switcherColumns } from "./components/features/quickOpen/quickOpenPicker";
import { projectSymbolRow } from "./components/features/symbols/symbolPicker";
import { SearchPanel } from "./components/features/search/searchPanel";
import { createSearchService } from "./components/features/search/searchService";
import { DiagnosticsPanel } from "./components/features/diagnostics/diagnosticsPanel";
import { Problem } from "../model/assist/diagnostics";
import { FileProblems } from "../model/assist/problems";

const HIGHLIGHT_LIMIT: int32 = 512 * 1024;
const CLOSED_KEPT: int32 = 20;
const DISK_POLL_MS: int32 = 1000;

export struct FileText {
	text: string;
	uri: string;
	error: string | null;
}

export interface Platform {
	clip: Clip;
	fail: (message: string) => void;
	read: (key: string) => FileText;
	store: (key: string, text: string) => string | null;
	stamps: (keys: string[]) => string[];
	files: () => string[];
	search: (q: Query, openDoc: (key: string) => Document | null) => ProjectResults;
	editorConfigs: (key: string) => EditorConfigFile[];
	keyOf: (shown: string) => string;
	keyOfUri: (uri: string) => string | null;
	shown: (key: string) => string;
	link: ((command: string) => Link | null) | null;
	rootUri: string | null;
	processId: int32 | null;
}

class Item {
	key: string;
	editor: Editor;
	syntax: Syntax | null;
	session: Session | null;
	serverNote: string;
	readonly reveal: Accessor<int32>;
	readonly revealAt: Setter<int32>;
	readonly told: Accessor<string>;
	readonly tell: Setter<string>;
	stamp: string = "";
	conflict: boolean = false;
	overwriteArmed: int32 = -1;

	constructor(key: string, editor: Editor, syntax: Syntax | null, session: Session | null, serverNote: string) {
		this.key = key;
		this.editor = editor;
		this.syntax = syntax;
		this.session = session;
		this.serverNote = serverNote;
		const [reveal, revealAt] = createSignal<int32>(-1, { equals: false });
		this.reveal = reveal;
		this.revealAt = revealAt;
		const [told, tell] = createSignal<string>("", { equals: false });
		this.told = told;
		this.tell = tell;
	}
}

struct Spot {
	key: string;
	at: int32;
}

export function App(platform: Platform, first: string | null): NeonNode {
	const tabs = new Tabs();
	const items = new Map<string, Item>();
	const connections = new Map<string, Connection>();
	const closed: Spot[] = [];
	const backSpots: Spot[] = [];
	const forwardSpots: Spot[] = [];
	const switcher = new Switcher();
	let switchKeys: string[] = [];
	let closeArmed: string | null = null;
	let closeArmedVersion = -1;
	let frame: ViewHandle | null = null;
	let cellWidth = 0.0;
	let rowHeight = 0.0;
	let width = 0.0;
	let height = 0.0;
	let strip: Strip = { cells: [], left: 0 };
	let empty: ViewHandle | null = null;
	let elsewhere = (files: Away[]): string | null => "nothing opens files yet";
	const [problemsSeen, setProblemsSeen] = createSignal<int32>(0, { equals: false });

	const sessionFor =(key: string, doc: Document, uri: string): [Session | null, string] => {
		const language = languageOf(key);
		if (language === null || platform.link === null) { return [null, ""]; }
		const { id, server } = language as Language;
		let connection = connections.get(server);
		if (connection === undefined) {
			const link = (platform.link as (command: string) => Link | null)(server);
			if (link === null) { return [null, `cannot start ${server}`]; }
			connection = new Connection(link as Link, server, platform.rootUri, platform.processId);
			(connection as Connection).editsElsewhere((files: Away[]): string | null => elsewhere(files));
			(connection as Connection).watch((): void => {
				setProblemsSeen(0);
			});
			connections.set(server, connection as Connection);
		}
		return [(connection as Connection).open(doc, uri, id), ""];
	};

	const load = (key: string, activate: boolean): string | null => {
		if (items.has(key)) {
			if (activate) { tabs.open(key); }
			return null;
		}
		const stamp = platform.stamps([key])[0];
		const file = platform.read(key);
		if (file.error !== null) { return file.error as string; }
		const editor = new Editor(new Document(file.text));
		editor.lineComment = lineCommentOf(key);
		editor.blockComment = blockCommentOf(key);
		editor.docComment = docCommentOf(key);
		const settings = editorConfigFor(platform.editorConfigs(key), key);
		editor.indent = indentFor(settings, guessIndent(editor.doc));
		editor.trimOnSave = settings.trimTrailingWhitespace ?? trimsOnSave(key);
		editor.finalNewlineOnSave = settings.insertFinalNewline ?? endsWithNewlineOnSave(key);
		const syntax = covers(key) && editor.doc.length() <= HIGHLIGHT_LIMIT ? new Syntax() : null;
		const [session, note] = sessionFor(key, editor.doc, file.uri);
		const item = new Item(key, editor, syntax, session, note);
		item.stamp = stamp;
		items.set(key, item);
		if (activate) { tabs.open(key); } else { const _added = tabs.add(key); }
		return null;
	};

	if (first !== null) {
		const failed = load(first as string, true);
		if (failed !== null) { platform.fail(failed as string); }
	}

	const [keys, setKeys] = createSignal<string[]>(tabs.keys());
	const [active, setActive] = createSignal<string>(tabs.active() === null ? "" : tabs.active() as string);
	const [tabLine, setTabLine] = createSignal<Row>({ spans: [] });
	const [focusAsked, askFocus] = createSignal<int32>(0);
	const [drawnGrid, setDrawnGrid] = createSignal<Grid>({ cellWidth: 0, rowHeight: 0 });
	const [opening, setOpening] = createSignal<boolean>(false);
	const [openBox, setOpenBox] = createSignal<Box>(NO_BOX);
	const [openSeen, setOpenSeen] = createSignal<int32>(0, { equals: false });
	const [switching, setSwitching] = createSignal<boolean>(false);
	const [switchBox, setSwitchBox] = createSignal<Box>(NO_BOX);
	const [switchSeen, setSwitchSeen] = createSignal<int32>(0, { equals: false });
	let switchPaths: string[] = [];
	let switchColumns = 0;
	let placeOpen: () => void = (): void => {};
	const quickOpen = new QuickOpen((): void => { placeOpen(); });

	const activeItem = (): Item | null => {
		const key = tabs.active();
		if (key === null) { return null; }
		const found = items.get(key as string);
		return found === undefined ? null : found as Item;
	};

	const focusActive = (): void => {
		const item = activeItem();
		if (item === null) {
			if (empty !== null) { (empty as ViewHandle).focus(); }
		} else {
			askFocus(focusAsked() + 1);
		}
	};

	const uriShown = (uri: string): string => {
		const key = platform.keyOfUri(uri);
		return key === null ? uri : platform.shown(key as string);
	};

	const tell = (message: string): void => {
		const item = activeItem();
		if (item !== null) { (item as Item).tell(message); }
	};

	const paintTabs = (): void => {
		const entries: TabEntry[] = tabs.keys().map((k: string): TabEntry => {
			const item = items.get(k);
			return { path: platform.shown(k), dirty: item !== undefined && (item as Item).editor.isDirty() };
		});
		const columns = cellWidth <= 0 ? 0 : Math.floor(width / cellWidth) as int32;
		strip = stripOf(entries, tabs.activeIndex(), strip.left, columns);
		setTabLine(tabRow(strip, entries, tabs.activeIndex(), columns));
	};

	const shownTabs = (): void => {
		setKeys(tabs.keys());
		setActive(tabs.active() === null ? "" : tabs.active() as string);
		paintTabs();
		focusActive();
	};

	const open = (key: string): string | null => {
		const failed = load(key, true);
		if (failed === null) { shownTabs(); }
		return failed;
	};

	const stored = (item: Item, text: string): string | null => {
		const version = item.editor.doc.version();
		if (item.conflict && item.overwriteArmed != version) {
			item.overwriteArmed = version;
			return `${platform.shown(item.key)} changed on disk since it was read: save again to overwrite it`;
		}
		const failed = platform.store(item.key, text);
		if (failed !== null) { return failed; }
		item.stamp = platform.stamps([item.key])[0];
		item.conflict = false;
		item.overwriteArmed = -1;
		return null;
	};

	const reloadItem = (item: Item): void => {
		const stamp = platform.stamps([item.key])[0];
		const file = platform.read(item.key);
		if (file.error !== null) {
			tell(file.error as string);
			return;
		}
		reloaded(item.editor, file.text);
		item.stamp = stamp;
		item.conflict = false;
		item.overwriteArmed = -1;
	};

	const checkDisk = (): void => {
		const keys = tabs.keys();
		if (keys.length == 0) { return; }
		const now = platform.stamps(keys);
		let changed = false;
		for (let i = 0; i < (keys.length as int32); i++) {
			const item = items.get(keys[i]) as Item;
			const shown = platform.shown(item.key);
			match (onDisk(item.stamp, now[i], item.editor.isDirty())) {
				OnDisk.Same => {}
				OnDisk.Reload => {
					reloadItem(item);
					changed = true;
				}
				OnDisk.Conflict => {
					item.stamp = now[i];
					item.conflict = true;
					tell(`${shown} changed on disk while it has unsaved edits`);
					changed = true;
				}
				OnDisk.Deleted => {
					item.stamp = "";
					item.editor.markUnsaved();
					tell(`${shown} was deleted on disk`);
					changed = true;
				}
			}
		}
		if (changed) { paintTabs(); }
	};
	const _polling = setInterval(checkDisk, DISK_POLL_MS);

	elsewhere = (files: Away[]): string | null => {
		const keys: string[] = [];
		for (const f of files) {
			const key = platform.keyOfUri(f.uri);
			if (key === null) { return `cannot open ${f.uri}`; }
			const failed = load(key as string, false);
			if (failed !== null) { return failed; }
			keys.push(key as string);
		}
		let skipped = 0;
		for (let i = 0; i < (files.length as int32); i++) {
			const editor = (items.get(keys[i]) as Item).editor;
			skipped += acceptLater(editor, editsIn(editor.doc, files[i]), editor.doc.version(), "");
		}
		shownTabs();
		if (skipped > 0) { tell(`left out ${skipped} edit${skipped == 1 ? "" : "s"} in other files that overlap another`); }
		return null;
	};

	const jumpTo = (key: string, at: int32): void => {
		const item = items.get(key);
		if (item === undefined) { return; }
		const it = item as Item;
		const inside = Math.min(at, it.editor.doc.length());
		it.editor.select(single(inside));
		it.revealAt(inside);
	};

	const here = (): Spot | null => {
		const item = activeItem();
		if (item === null) { return null; }
		return { key: (item as Item).key, at: (item as Item).editor.selections.primaryRange().head };
	};

	const goTo = (key: string): string | null => {
		const from = here();
		const failed = open(key);
		if (failed !== null) { return failed; }
		if (from !== null && (from as Spot).key != key) {
			backSpots.push(from as Spot);
			forwardSpots.length = 0;
		}
		return null;
	};

	const close = (key: string): void => {
		const item = items.get(key);
		if (item === undefined) { return; }
		const it = item as Item;
		if (it.editor.isDirty() && !(closeArmed == key && closeArmedVersion == it.editor.doc.version())) {
			closeArmed = key;
			closeArmedVersion = it.editor.doc.version();
			tell(`${platform.shown(key)} has unsaved changes: ctrl+s saves them, closing again drops them`);
			return;
		}
		closeArmed = null;
		if (it.session !== null) { (it.session as Session).close(); }
		items.delete(key);
		closed.push({ key, at: it.editor.selections.primaryRange().head });
		if (closed.length > CLOSED_KEPT) { closed.shift(); }
		tabs.close(key);
		shownTabs();
	};

	const navigate = (back: boolean): void => {
		const from = back ? backSpots : forwardSpots;
		const to = back ? forwardSpots : backSpots;
		while (from.length > 0) {
			const spot = from.pop() as Spot;
			const now = here();
			if (open(spot.key) !== null) { continue; }
			if (now !== null) { to.push(now as Spot); }
			jumpTo(spot.key, spot.at);
			return;
		}
	};

	const placeSwitcher = (): void => {
		if (!switcher.shown(performance.now()) || cellWidth <= 0) {
			if (switching()) { setSwitching(false); }
			return;
		}
		switchPaths = switchKeys.map((k: string): string => platform.shown(k));
		switchColumns = switcherColumns(switchPaths);
		setSwitchBox(pickerBox(switchColumns, switchPaths.length as int32, PICKER_ROWS, rowHeight, width, cellWidth, rowHeight));
		setSwitchSeen(0);
		if (!switching()) { setSwitching(true); }
	};

	placeOpen = (): void => {
		if (!quickOpen.showing()) {
			if (opening()) { setOpening(false); }
			return;
		}
		if (cellWidth <= 0) { return; }
		const total = quickOpen.rows().length as int32;
		const columns = quickOpenColumns(width, cellWidth, PADDING);
		const count = Math.max(1, Math.min(PICKER_ROWS, (Math.floor(height / rowHeight) as int32) - 4));
		setOpenBox(pickerBox(columns, total, count, rowHeight, width, cellWidth, rowHeight));
		setOpenSeen(0);
		if (!opening()) { setOpening(true); }
	};

	const showQuickOpen = (): void => {
		quickOpen.files(platform.files());
		const current = tabs.active();
		quickOpen.history(tabs.recent().map((k: string): string => platform.shown(k)), current === null ? null : platform.shown(current as string));
		quickOpen.query("");
		quickOpen.show();
	};

	const hideQuickOpen = (): void => {
		quickOpen.hide();
		focusActive();
	};

	const confirmQuickOpen = (): void => {
		const chosen = quickOpen.chosen();
		const line = quickOpen.line();
		const column = quickOpen.column();
		hideQuickOpen();
		if (chosen === null) { return; }
		const key = platform.keyOf(chosen as string);
		const failed = goTo(key);
		if (failed !== null) {
			tell(failed as string);
			return;
		}
		if (line === null) { return; }
		const doc = (items.get(key) as Item).editor.doc;
		const l = Math.max(0, Math.min((line as int32) - 1, doc.lineCount() - 1));
		const c = column === null ? 0 : Math.max(0, (column as int32) - 1);
		jumpTo(key, Math.min(doc.lineStart(l) + c, doc.lineEnd(l)));
	};

	const [listingSymbols, setListingSymbols] = createSignal<boolean>(false);
	const [symbolBox, setSymbolBox] = createSignal<Box>(NO_BOX);
	const [symbolSeen, setSymbolSeen] = createSignal<int32>(0, { equals: false });
	let placeSymbols: () => void = (): void => {};
	const projectSymbols = new ProjectSymbols((uri: string): boolean => {
		const key = platform.keyOfUri(uri);
		return key !== null && platform.shown(key as string) != key;
	}, tell, (): void => { placeSymbols(); });

	placeSymbols = (): void => {
		if (!projectSymbols.shown()) {
			if (listingSymbols()) { setListingSymbols(false); }
			return;
		}
		if (cellWidth <= 0) { return; }
		const total = projectSymbols.rows().length as int32;
		const columns = quickOpenColumns(width, cellWidth, PADDING);
		const count = Math.max(1, Math.min(PICKER_ROWS, (Math.floor(height / rowHeight) as int32) - 4));
		setSymbolBox(pickerBox(columns, total, count, rowHeight, width, cellWidth, rowHeight));
		setSymbolSeen(0);
		if (!listingSymbols()) { setListingSymbols(true); }
	};

	const showProjectSymbols = (): void => {
		const item = activeItem();
		const session = item === null ? null : (item as Item).session;
		projectSymbols.open({
			ask: (query: string, done: (found: ProjectSymbol[] | null) => void): int32 =>
				session === null ? -1 : (session as Session).workspaceSymbols(query, done),
			cancel: (id: int32): void => { if (session !== null) { (session as Session).cancel(id); } },
			refusal: (): string => refusalOf(session, "does not find symbols across the project"),
		});
	};

	const hideProjectSymbols = (): void => {
		projectSymbols.close();
		focusActive();
	};

	const [searchOpen, setSearchOpen] = createSignal<boolean>(false, { equals: false });
	const [problemsOpen, setProblemsOpen] = createSignal<boolean>(false, { equals: false });

	const openHit = (key: string, hit: Hit): void => {
		const failed = goTo(key);
		if (failed !== null) {
			tell(failed as string);
			return;
		}
		const doc = (items.get(key) as Item).editor.doc;
		const line = Math.min(hit.line, doc.lineCount() - 1);
		jumpTo(key, Math.min(doc.lineStart(line) + hit.from, doc.lineEnd(line)));
	};

	const openDoc = (key: string): Document | null => {
		const item = items.get(key);
		return item === undefined ? null : (item as Item).editor.doc;
	};

	const searching = createSearchService(searchOpen, (q: Query): ProjectResults => platform.search(q, openDoc), openHit);

	const problemFiles = (): FileProblems[] => {
		let out: FileProblems[] = [];
		for (const [server, connection] of connections) { out = out.concat(connection.files()); }
		return out;
	};

	const workspace: Workspace = {
		quickOpen: showQuickOpen,
		projectSearch: (): void => { setSearchOpen(true); },
		projectSymbols: showProjectSymbols,
		stepSearch: (forward: boolean): boolean => searching.step(forward),
		projectDiagnostics: (): void => { setProblemsOpen(true); },
		openAt: (uri: string, line: int32, character: int32): string | null => {
			const key = platform.keyOfUri(uri);
			if (key === null) { return `cannot open ${uri}`; }
			const failed = goTo(key as string);
			if (failed !== null) { return failed; }
			jumpTo(key as string, offsetOf((items.get(key as string) as Item).editor.doc, { line, character }));
			return null;
		},
		closeTab: (): void => {
			const key = tabs.active();
			if (key !== null) { close(key as string); }
		},
		activateTab: (index: int32): void => {
			const count = tabs.keys().length as int32;
			if (count == 0) { return; }
			tabs.activate(index < 0 || index >= count ? count - 1 : index);
			shownTabs();
		},
		stepTab: (forward: boolean): void => {
			if (forward) { tabs.next(); } else { tabs.previous(); }
			shownTabs();
		},
		switchTabs: (last: boolean): void => {
			if (switcher.holding()) {
				switcher.move(!last);
			} else {
				switchKeys = tabs.recent();
				switcher.open(switchKeys.length as int32, last, performance.now());
				setTimeout((): void => { placeSwitcher(); }, SWITCHER_DELAY_MS + 20);
			}
			placeSwitcher();
		},
		keyUp: (ctrl: boolean): void => {
			if (ctrl || !switcher.holding()) { return; }
			const picked = switcher.released();
			placeSwitcher();
			if (picked === null || (picked as int32) >= switchKeys.length) { return; }
			const failed = open(switchKeys[picked as int32]);
			if (failed !== null) { tell(failed as string); }
		},
		reloadFile: (): void => {
			const item = activeItem();
			if (item !== null) { reloadItem(item as Item); }
			paintTabs();
		},
		reopenClosed: (): void => {
			while (closed.length > 0) {
				const spot = closed.pop() as Spot;
				if (open(spot.key) === null) {
					jumpTo(spot.key, spot.at);
					return;
				}
			}
		},
		navigate,
		changed: (): void => { paintTabs(); },
		measured: (cell: float64, row: float64): void => {
			if (cell == cellWidth && row == rowHeight) { return; }
			cellWidth = cell;
			rowHeight = row;
			setDrawnGrid({ cellWidth: cell, rowHeight: row });
			paintTabs();
		},
	};

	const emptyKey = (e: NeonEvent): void => {
		const press: KeyPress = { key: e.key, ctrl: e.ctrlKey, alt: e.altKey, shift: e.shiftKey, meta: e.metaKey };
		match (chordOf(press)) {
			"ctrl+p" | "ctrl+e" => { showQuickOpen(); }
			"ctrl+shift+t" => { workspace.reopenClosed(); }
			"ctrl+shift+f" => { workspace.projectSearch(); }
			"ctrl+shift+m" => { workspace.projectDiagnostics(); }
			_ => {}
		}
	};

	const confirmProjectSymbol = (): void => {
		const picked = projectSymbols.confirm();
		focusActive();
		if (picked === null) { return; }
		const s = picked as ProjectSymbol;
		const failed = workspace.openAt(s.uri, s.line, s.character);
		if (failed !== null) { tell(failed as string); }
	};

	return <Void style={{ backgroundColor: BACKGROUND, padding: PADDING }}>
		<GridContext value={{ grid: drawnGrid }}>
		<View
			style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
			ref={(handle: ViewHandle): void => { frame = handle; }}
			onLayout={(e: NeonEvent): void => {
				width = e.width;
				height = e.height;
				if (cellWidth == 0 && frame !== null) {
					const grid = measuredGrid(frame as ViewHandle);
					if (grid.cellWidth > 0 && grid.rowHeight > 0) { workspace.measured(grid.cellWidth, grid.rowHeight); }
				}
				paintTabs();
				placeOpen();
				placeSymbols();
			}}
		>
			<TabBar
				row={tabLine()}
				hit={(column: int32): TabHit | null => hitIn(strip, column)}
				activate={(index: int32): void => { workspace.activateTab(index); }}
				close={(index: int32): void => {
					const all = tabs.keys();
					if (index >= 0 && index < all.length) { close(all[index]); }
				}}
			/>
			{ForKeyedBy<string, string>({
				each: keys,
				keyed: (k: string): string => k,
				children: (k: Accessor<string>): NeonNode => {
					const item = items.get(k()) as Item;
					return <View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0, display: active() == item.key ? "flex" : "none" }}>
						<EditorPane
							editor={item.editor}
							path={accessor((): string => platform.shown(item.key))}
							syntax={item.syntax}
							clip={platform.clip}
							save={(text: string): string | null => stored(item, text)}
							fail={platform.fail}
							session={item.session}
							serverNote={accessor((): string => item.serverNote)}
							workspace={workspace}
							active={accessor((): boolean => active() == item.key)}
							focusAsked={focusAsked}
							reveal={item.reveal}
							onRevealed={(): void => { item.revealAt(-1); }}
							told={item.told}
						/>
					</View>;
				},
			})}
			<Show when={keys().length == 0}>
				<View
					style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0, justifyContent: "center", alignItems: "center" }}
					focusable
					ref={(handle: ViewHandle): void => {
						empty = handle;
						onSettled((): Cleanup | null => {
							handle.focus();
							return (): void => { empty = null; };
						});
					}}
					onKeyDown={emptyKey}
				>
					<LineRow
						row={{ spans: [{ text: "ctrl+p opens a file · ctrl+shift+t reopens the last one closed", style: { color: MUTED } }] }}
					/>
				</View>
			</Show>
			<SearchPanel
				open={searchOpen()}
				service={searching}
				shown={platform.shown}
				onClose={(): void => {
					setSearchOpen(false);
					focusActive();
				}}
			/>
			<DiagnosticsPanel
				open={problemsOpen()}
				files={tracked(problemsSeen, (): FileProblems[] => problemFiles())}
				shown={uriShown}
				onOpen={(uri: string, p: Problem): void => {
					const failed = workspace.openAt(uri, p.line, p.character);
					if (failed !== null) { tell(failed as string); }
				}}
				onClose={(): void => {
					setProblemsOpen(false);
					focusActive();
				}}
			/>
			<Picker
				placeholder="file"
				shown={opening()}
				box={openBox()}
				count={tracked(openSeen, (): int32 => quickOpen.rows().length as int32)}
				selected={tracked(openSeen, (): int32 => quickOpen.selected)}
				row={(k: int32, columns: int32): Row => {
					openSeen();
					return quickOpenRow(quickOpen, k, columns);
				}}
				onQuery={(text: string): void => { quickOpen.query(text); }}
				onMove={(m: MenuMove): void => { quickOpen.move(m); }}
				onConfirm={confirmQuickOpen}
				onCancel={hideQuickOpen}
			/>
			<Picker
				placeholder="symbol"
				shown={listingSymbols()}
				box={symbolBox()}
				count={tracked(symbolSeen, (): int32 => projectSymbols.rows().length as int32)}
				selected={tracked(symbolSeen, (): int32 => projectSymbols.selected)}
				row={(k: int32, columns: int32): Row => {
					symbolSeen();
					return projectSymbolRow(projectSymbols, uriShown, k, columns);
				}}
				onQuery={(text: string): void => { projectSymbols.query(text); }}
				onMove={(m: MenuMove): void => { projectSymbols.move(m); }}
				onConfirm={confirmProjectSymbol}
				onCancel={hideProjectSymbols}
			/>
			<Show when={switching()}>
				<View
					style={{
						position: "absolute",
						left: switchBox().x,
						top: switchBox().y,
						width: switchBox().width,
						padding: PADDING,
						backgroundColor: PANEL,
					}}>
					<ListWindow
						count={tracked(switchSeen, (): int32 => Math.min(PICKER_ROWS, switchPaths.length as int32))}
						capacity={tracked(switchSeen, (): int32 => Math.min(PICKER_ROWS, switchPaths.length as int32))}
						selected={tracked(switchSeen, (): int32 => switcher.selected)}
						columns={tracked(switchSeen, (): int32 => switchColumns)}
						row={(k: int32, columns: int32): Row => {
							switchSeen();
							return fileRow(switchPaths[k], [], columns);
						}}
					/>
				</View>
			</Show>
		</View>
		</GridContext>
	</Void>;
}
