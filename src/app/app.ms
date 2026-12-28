import { NeonNode } from "../../../neon/src/render/node";
import { NeonEvent } from "../../../neon/src/render/event";
import { useKeyboard, useSafeAreaInsets } from "../../../neon/src/render/environment";
import { createSignal } from "../../../neon/src/core/signal";
import { createMemo } from "../../../neon/src/core/memo";
import { createEffect } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { Show } from "../../../neon/src/macros/ui/flow";
import { Void } from "../../../neon/src/components/primitives";
import { Document } from "../model/core/document";
import { Problem } from "../model/assist/diagnostics";
import { ProjectSymbol } from "../model/assist/projectSymbols";
import { Query } from "../model/navigation/find";
import { shownUri } from "../model/workspace/disk";
import { Hit, ProjectResults } from "../model/workspace/projectSearch";
import { OpenFile, offsetAt } from "../model/workspace/workbench";
import { Closing } from "../model/workspace/closing";
import { Workspace } from "../model/workspace/workspace";
import { Session } from "../lsp/session";
import { offsetOf } from "../lsp/protocol/position";
import { filePath } from "../lsp/protocol/uri";
import { projectSymbolProvider } from "../lsp/providers";
import { markedPath } from "../view/status";
import { BACKGROUND, PADDING } from "./theme";
import { OwnWindow, Platform, PlatformContext } from "./platform";
import { Documents, Item } from "./services/documents";
import { NoticeContext } from "./services/notices";
import { WorkspaceContext } from "./services/workspace";
import { Backdrop } from "./components/ui/backdrop";
import { CellGrid } from "./components/ui/grid";
import { Tab, TabBar } from "./components/features/tabs/tabBar";
import { EditorStack } from "./components/features/tabs/editorStack";
import { EmptyState } from "./components/features/tabs/emptyState";
import { createTabSwitch } from "./components/features/tabs/tabSwitch";
import { TabSwitcher } from "./components/features/tabs/tabSwitcher";
import { QuickOpenPicker } from "./components/features/quickOpen/quickOpenPicker";
import { ProjectSymbolPicker } from "./components/features/symbols/symbolPicker";
import { SearchPanel } from "./components/features/search/searchPanel";
import { createSearchService } from "./components/features/search/searchService";
import { DiagnosticsPanel } from "./components/features/diagnostics/diagnosticsPanel";

export enum Overlay { None, Files, Symbols }

// The editor window: the open files under their tabs, the project's pickers and panels, and the
// services they share. One picker shows at a time.
export function App(platform: Platform, first: string | null): NeonNode {
	const disk = platform.disk;
	const [focusAsked, askFocus] = createSignal<int32>(0);
	let asks = 0;
	const focusActive = (): void => {
		asks += 1;
		askFocus(asks);
	};
	const docs = new Documents(platform, first, focusActive);
	const bench = docs.bench;
	const tell = docs.notices.tell;
	const own = platform.window;
	if (own !== null) {
		const closing = new Closing({
			unsaved: (): OpenFile[] => bench.unsaved(),
			shown: disk.shown,
			saveAll: (): boolean => docs.saveAll(),
			ask: (own as OwnWindow).ask,
			tell,
			now: (): float64 => performance.now(),
		});
		(own as OwnWindow).guard((): boolean => closing.mayClose());
		const project = platform.rootUri === null ? null : filePath(platform.rootUri as string);
		createEffect<string>(
			(prev: string | null): string => {
				const key = docs.active();
				if (key != "") { return `medic ${markedPath(disk.shown(key), docs.item(key).dirty())}`; }
				return project === null ? "medic" : `medic ${project as string}`;
			},
			(title: string, prev: string | null): Cleanup | null => {
				(own as OwnWindow).setTitle(title);
				return null;
			},
		);
	}
	const closeWithoutTab = own === null ? null : (own as OwnWindow).closeWithoutTab;
	const [width, setWidth] = createSignal<float64>(0);
	const [height, setHeight] = createSignal<float64>(0);
	const [overlay, setOverlay] = createSignal<Overlay>(Overlay.None);
	const [searchOpen, setSearchOpen] = createSignal<boolean>(false, { equals: false });
	const [problemsOpen, setProblemsOpen] = createSignal<boolean>(false, { equals: false });

	const closeOverlay = (): void => {
		setOverlay(Overlay.None);
		focusActive();
	};
	const told = (failed: string | null): void => {
		if (failed !== null) { tell(failed as string); }
	};
	const openAt = (uri: string, line: int32, character: int32): string | null => {
		const key = disk.keyOfUri(uri);
		if (key === null) { return `cannot open ${uri}`; }
		return bench.goToAt(key as string, (doc: Document): int32 => offsetOf(doc, { line, character }));
	};
	const openDoc = (key: string): Document | null => {
		const file = bench.file(key);
		return file === null ? null : (file as OpenFile).editor.doc;
	};
	const activeSession = (): Session | null => {
		const item = docs.activeItem();
		return item === null ? null : (item as Item).session;
	};
	const searching = createSearchService(
		searchOpen,
		(q: Query): ProjectResults => disk.search(q, openDoc),
		(key: string, hit: Hit): void => { told(bench.goToAt(key, (doc: Document): int32 => offsetAt(doc, hit.line, hit.from))); },
	);
	const switching = createTabSwitch(
		(): string[] => bench.recent(),
		(key: string): void => { told(bench.open(key)); },
		(): float64 => performance.now(),
	);

	const workspace: Workspace = {
		quickOpen: (): void => { setOverlay(Overlay.Files); },
		projectSearch: (): void => { setSearchOpen(true); },
		projectSymbols: (): void => { setOverlay(Overlay.Symbols); },
		stepSearch: (forward: boolean): boolean => searching.step(forward),
		projectDiagnostics: (): void => { setProblemsOpen(true); },
		openAt,
		closeTab: (): void => {
			if (closeWithoutTab !== null && bench.active() === null) { (closeWithoutTab as () => void)(); }
			else { bench.closeActive(); }
		},
		activateTab: (index: int32): void => { bench.activateTab(index); },
		stepTab: (forward: boolean): void => { bench.stepTab(forward); },
		switchTabs: switching.step,
		keyUp: switching.keyUp,
		reopenClosed: (): void => { bench.reopenClosed(); },
		reloadFile: (): void => { bench.reloadActive(); },
		navigate: (back: boolean): void => { bench.navigate(back); },
	};

	const tabs = createMemo<Tab[]>((): Tab[] => docs.keys().map((k: string): Tab => ({ path: disk.shown(k), dirty: docs.item(k).dirty })));
	const activeTab = createMemo<int32>((): int32 => docs.keys().indexOf(docs.active()) as int32);

	const insets = useSafeAreaInsets();
	const keyboard = useKeyboard();
	return <Void style={{
		backgroundColor: BACKGROUND,
		paddingTop: PADDING + insets().top,
		paddingRight: PADDING + insets().right,
		paddingBottom: PADDING + Math.max(insets().bottom, keyboard().height),
		paddingLeft: PADDING + insets().left,
	}}>
		<Backdrop />
		<PlatformContext value={platform}>
		<NoticeContext value={docs.notices}>
		<WorkspaceContext value={workspace}>
		<CellGrid
			onLayout={(e: NeonEvent): void => {
				setWidth(e.width);
				setHeight(e.height);
			}}
		>
			<TabBar
				tabs={tabs()}
				active={activeTab()}
				onActivate={(index: int32): void => { bench.activateTab(index); }}
				onClose={(index: int32): void => { bench.closeAt(index); }}
			/>
			<EditorStack documents={docs} focusAsked={focusAsked()} quiet={overlay() != Overlay.None} />
			<Show when={docs.keys().length == 0}>
				<EmptyState notice={docs.notices.notice()} focusAsked={focusAsked()} />
			</Show>
			<SearchPanel
				open={searchOpen()}
				service={searching}
				shown={disk.shown}
				onClose={(): void => {
					setSearchOpen(false);
					focusActive();
				}}
			/>
			<DiagnosticsPanel
				open={problemsOpen()}
				files={docs.servers.problems()}
				shown={(uri: string): string => shownUri(disk, uri)}
				onOpen={(uri: string, p: Problem): void => { told(openAt(uri, p.line, p.character)); }}
				onClose={(): void => {
					setProblemsOpen(false);
					focusActive();
				}}
			/>
			<Show when={overlay() == Overlay.Files}>
				<QuickOpenPicker
					recent={bench.recent()}
					current={docs.active() == "" ? null : docs.active()}
					width={width()}
					height={height()}
					onPick={(key: string, line: int32 | null, column: int32 | null): void => {
						told(line === null ? bench.goTo(key)
							: bench.goToAt(key, (doc: Document): int32 => offsetAt(doc, (line as int32) - 1, column === null ? 0 : (column as int32) - 1)));
					}}
					onClose={closeOverlay}
				/>
			</Show>
			<Show when={overlay() == Overlay.Symbols}>
				<ProjectSymbolPicker
					provider={projectSymbolProvider(activeSession())}
					width={width()}
					height={height()}
					onPick={(s: ProjectSymbol): void => { told(openAt(s.uri, s.line, s.character)); }}
					onClose={closeOverlay}
				/>
			</Show>
			<Show when={switching.shown()}>
				<TabSwitcher
					paths={switching.keys().map((k: string): string => disk.shown(k))}
					selected={switching.selected()}
					width={width()}
				/>
			</Show>
		</CellGrid>
		</WorkspaceContext>
		</NoticeContext>
		</PlatformContext>
	</Void>;
}

when (testBuild) {
	import { flush } from "../../../neon/src/core/runtime";
	import { neonEvent } from "../../../neon/src/render/event";
	import { Host, HostNode, MockNode, fireEventWith, mockHost, mockNode, render } from "../../../neon/src/render/host";
	import { Clip } from "../commands/index";
	import { framed } from "../lsp/protocol/rpc";
	import { CloseQuestion } from "../model/workspace/closing";
	import { Link } from "../lsp/session";
	import { MemoryDisk } from "../model/workspace/testing";
	import { VEvent } from "../../../neon/src/render/node";
	import { KeyPlatform } from "../input/keymap";
	import { DEFAULT_LOOK } from "./theme";
	import { textsIn } from "./components/ui/testing";
	import { VoidWindow } from "./components/ui/voidWindow";
	import { KeysContext } from "./keys";

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	function handling(n: MockNode, event: string): MockNode | null {
		if (n.events.some((e: VEvent): boolean => e.name == event)) { return n; }
		for (const c of n.children) {
			const found = handling(c, event);
			if (found !== null) { return found; }
		}
		return null;
	}

	test "with no tab open, ctrl+p opens quick open over the empty state, and the file picked opens in its place" {
		const fake = new MemoryDisk();
		fake.put("a.ms", "alpha", "1");
		fake.put("src/b.ms", "bravo", "1");
		const platform: Platform = { disk: fake.disk(), clip: NO_CLIP, fail: (m: string): void => {}, link: null, rootUri: null, processId: null };
		const root = mockNode("root");
		const app: NeonNode = (host: Host, parent: HostNode, before: HostNode | null): void => { App(platform, null)(host, parent, before); };
		const dispose = render(<KeysContext value={KeyPlatform.Other}>{app}</KeysContext>, mockHost(), root as unknown as HostNode);
		flush();
		const hinted = (): boolean => textsIn(root).some((t: string): boolean => t.startsWith("ctrl+p opens a file"));
		assert hinted() && handling(root, "onChangeText") === null;
		const ctrlP: NeonEvent = { ...neonEvent("keydown"), key: "p", ctrlKey: true };
		fireEventWith(handling(root, "onKeyDown") as MockNode, "onKeyDown", ctrlP);
		flush();
		const field = handling(root, "onChangeText") as MockNode;
		const typed: NeonEvent = { ...neonEvent("change"), value: "b.ms" };
		fireEventWith(field, "onChangeText", typed);
		flush();
		const enter: NeonEvent = { ...neonEvent("keydown"), key: "Enter" };
		fireEventWith(field, "onKeyDown", enter);
		flush();
		assert !hinted() && handling(root, "onChangeText") === null;
		dispose();
	}

	class AppWindow {
		readonly asked: string[] = [];
		private readonly sent: string[] = [];
		readonly fake: MemoryDisk = new MemoryDisk();
		readonly window: VoidWindow;
		private inbox: string = "";
		private ready: () => void = (): void => {};

		constructor(own: OwnWindow | null = null) {
			this.fake.put("a.ms", "one\n", "1");
			this.fake.put("b.ms", "two\n", "1");
			this.fake.put("c.ms", "six\n", "1");
			const search = (q: Query, openDoc: (key: string) => Document | null): ProjectResults => {
				this.asked.push(q.text);
				return { files: [{ key: "b.ms", hits: [{ line: 0, from: 1, to: 2, text: "two", textFrom: 0 }] }], matches: 1, limitReached: false };
			};
			const link: Link = {
				send: (bytes: string): boolean => {
					this.sent.push(bytes);
					return true;
				},
				take: (): string => {
					const bytes = this.inbox;
					this.inbox = "";
					return bytes;
				},
				ended: (): boolean => false,
				stop: (): void => {},
				listen: (ready: () => void): void => { this.ready = ready; },
			};
			const platform: Platform = {
				disk: { ...this.fake.disk(), search },
				clip: NO_CLIP,
				fail: (m: string): void => {},
				link: (command: string): Link | null => link,
				rootUri: "file:///p",
				processId: null,
				window: own,
			};
			const app: NeonNode = (host: Host, parent: HostNode, before: HostNode | null): void => { App(platform, "a.ms")(host, parent, before); };
			this.window = new VoidWindow(<KeysContext value={KeyPlatform.Other}>{app}</KeysContext>);
		}

		serverAnswers(method: string, result: string): void {
			const asked = this.sent.filter((m: string): boolean => m.includes(`"method":"${method}"`));
			if (asked.length == 0) { throw new Error(`the server was not asked ${method}`); }
			const last = asked[asked.length - 1];
			const id = parseInt(last.slice(last.indexOf("\"id\":") + 5));
			this.serverSays(`{"jsonrpc":"2.0","id":${id},"result":${result}}`);
			this.window.layOut();
		}

		serverSays(message: string): void {
			this.inbox = framed(message);
			this.ready();
			flush();
		}
	}

	test "quick open from the palette takes the keys, and the file picked takes them next" {
		const { window, fake } = new AppWindow();
		window.runFromPalette("quick open");
		window.type("b.ms");
		window.press("Enter");
		window.type("x");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "b.ms=xtwo\n", fake.stored.join("|");
	}

	test "the project search from the palette takes the keys, and the hit opened takes them next" {
		const { window, fake, asked } = new AppWindow();
		window.runFromPalette("project search");
		window.type("w");
		window.press("Enter");
		window.press("Enter");
		window.type("x");
		window.runFromPalette("save");
		assert asked.join("|") == "w" && fake.stored.join("|") == "b.ms=txwo\n", `${asked.join("|")}; ${fake.stored.join("|")}`;
	}

	test "the problems panel from the palette takes the keys, and Escape gives them back to the text" {
		const { window, fake } = new AppWindow();
		window.runFromPalette("project diagnostics");
		window.type("x");
		window.press("Escape");
		window.type("y");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "a.ms=yone\n", fake.stored.join("|");
	}

	const EDIT_OF_B = "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"workspace/applyEdit\",\"params\":{\"edit\":{\"changes\":{\"file:///p/b.ms\":["
		+ "{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":0}},\"newText\":\"2\"}]}}}}";

	test "a file opened at a far column shows that column, in a new tab and in one scrolled away from it" {
		const { window, fake } = new AppWindow();
		fake.put("d.ms", `ab start cd${" ".repeat(200)}needle\n`, "1");
		const open = (place: string): void => {
			window.runFromPalette("quick open");
			window.type(place);
			window.press("Enter");
		};
		open("d.ms:1:218");
		assert window.draws("needle"), "in a new tab";
		open("d.ms:1:4");
		assert window.draws("start"), "scrolled away";
	}

	test "a definition left of the view is gone to in sight whole" {
		const app = new AppWindow();
		const { window, fake } = app;
		fake.put("d.ms", `ab target cd\n${" ".repeat(200)}needle\n`, "1");
		app.serverAnswers("initialize", "{\"capabilities\":{\"definitionProvider\":true}}");
		window.runFromPalette("quick open");
		window.type("d.ms:2");
		window.press("Enter");
		window.press("End");
		assert !window.draws("target");
		window.runFromPalette("go to definition");
		app.serverAnswers("textDocument/definition", "{\"uri\":\"file:///p/d.ms\",\"range\":{\"start\":{\"line\":0,\"character\":3},\"end\":{\"line\":0,\"character\":9}}}");
		assert window.draws("target");
	}

	test "a server's edit of a file that is not open adds its tab behind and leaves quick open the keys" {
		const app = new AppWindow();
		const { window, fake } = app;
		window.runFromPalette("quick open");
		app.serverSays(EDIT_OF_B);
		window.type("c.ms");
		window.press("Enter");
		window.type("x");
		window.runFromPalette("save");
		for (const _tab of ["b.ms", "a.ms"]) {
			window.runFromPalette("next tab");
			window.runFromPalette("save");
		}
		assert fake.stored.join("|") == "c.ms=xsix\n|b.ms=2two\n|a.ms=one\n", fake.stored.join("|");
	}

	test "a server's edit that comes with no tab open shows the file it opens, and its text takes the keys" {
		const app = new AppWindow();
		const { window, fake } = app;
		window.runFromPalette("close tab");
		app.serverSays(EDIT_OF_B);
		window.type("x");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "b.ms=2xtwo\n", fake.stored.join("|");
	}

	test "a server's edit that comes with no tab open leaves quick open the keys" {
		const app = new AppWindow();
		const { window, fake } = app;
		window.runFromPalette("close tab");
		window.press("p", "", true);
		app.serverSays(EDIT_OF_B);
		window.type("c.ms");
		window.press("Enter");
		window.type("x");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "c.ms=xsix\n", fake.stored.join("|");
	}

	test "a press on the empty part of the tab bar leaves the keys where they are" {
		const { window, fake } = new AppWindow();
		window.click(600, 10);
		window.type("x");
		window.runFromPalette("quick open");
		window.click(600, 10);
		window.type("b.ms");
		window.press("Enter");
		window.type("y");
		window.runFromPalette("save");
		window.runFromPalette("next tab");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "b.ms=ytwo\n|a.ms=xone\n", fake.stored.join("|");
	}

	test "a press on the window's margin leaves the keys with the text" {
		const { window, fake } = new AppWindow();
		window.click(300, 2);
		window.type("x");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "a.ms=xone\n", fake.stored.join("|");
	}

	test "a press on the search panel's note, its edge, a toggle or below its hits leaves the keys with its field, and the toggle turns" {
		const { window, asked } = new AppWindow();
		window.runFromPalette("project search");
		window.type("w");
		const note = window.boxOf("Enter searches");
		const y = note.y + 5;
		const cell = DEFAULT_LOOK.fontSize * 0.6;
		window.click(note.x + 14 * cell, y);
		window.type("o");
		window.click(note.x - 3, y);
		window.type("r");
		window.press("Enter");
		assert asked.join("|") == "wor", asked.join("|");
		window.click(note.x + cell, y);
		window.type("k");
		window.click(note.x + 5 * cell, y);
		window.type("s");
		window.click(note.x + cell, window.boxOf("  1: ").y + 60);
		window.type("!");
		window.press("Enter");
		assert asked.join("|") == "wor|wor|work|works!", asked.join("|");
	}

	test "a press beside the search panel's field leaves the keys with the text that has them, and one on a hit opens it and gives them to its text" {
		const { window, fake } = new AppWindow();
		window.runFromPalette("project search");
		window.type("w");
		window.press("Enter");
		const text = window.boxOf("one");
		window.click(text.x + 1, text.y + 5);
		const note = window.boxOf("1 match in 1 file");
		window.click(note.x + 100, note.y + 5);
		window.type("x");
		window.runFromPalette("save");
		const hit = window.boxOf("  1: ");
		window.click(hit.x + 3, hit.y + 5);
		window.type("y");
		window.runFromPalette("save");
		assert fake.stored.join("|") == "a.ms=xone\n|b.ms=tywo\n", fake.stored.join("|");
	}

	test "a press on the problems panel's note or edge gives it the keys the text had" {
		const { window, fake } = new AppWindow();
		for (const [beside, along] of [[3, 1], [-3, 300]] as Array<[int32, int32]>) {
			window.runFromPalette("project diagnostics");
			const text = window.boxOf("one");
			window.click(text.x + along, text.y + 5);
			const note = window.boxOf("no problems");
			window.click(note.x + beside, note.y + 5);
			window.type("x");
			window.press("Escape");
			window.type("y");
		}
		window.runFromPalette("save");
		assert fake.stored.join("|") == "a.ms=yoney\n", fake.stored.join("|");
	}

	class FakeOwnWindow {
		readonly asked: string[] = [];
		readonly titles: string[] = [];
		answer: int32 = 2;
		closes: int32 = 0;
		mayClose: () => boolean = (): boolean => false;

		own(): OwnWindow {
			return {
				guard: (mayClose: () => boolean): void => { this.mayClose = mayClose; },
				ask: (question: CloseQuestion): Result<int32, string> => {
					this.asked.push(`${question.title}: ${question.message}`);
					return Result.ok(this.answer);
				},
				closeWithoutTab: (): void => { this.closes += 1; },
				setTitle: (title: string): void => { this.titles.push(title); },
			};
		}
	}

	test "closing the window over unsaved text names the files, and Save All stores each as its own save does" {
		const own = new FakeOwnWindow();
		const { window, fake } = new AppWindow(own.own());
		assert own.mayClose() && own.asked.length == 0;
		window.press("End");
		window.type("x ");
		window.runFromPalette("quick open");
		window.type("b.ms");
		window.press("Enter");
		window.type("y");
		own.answer = 0;
		assert own.mayClose() && fake.stored.join("|") == "a.ms=onex\n|b.ms=ytwo\n", fake.stored.join("|");
		assert own.asked.length == 1 && own.asked[0].startsWith("2 files have unsaved changes: a.ms\nb.ms\n"), own.asked.join("|");
	}

	test "the key that closes a tab closes the window once no tab is left" {
		const own = new FakeOwnWindow();
		const { window } = new AppWindow(own.own());
		window.press("w", "", true);
		assert own.closes == 0;
		window.press("w", "", true);
		assert own.closes == 1;
	}

	function holdCloseKey(window: VoidWindow): void {
		window.press("w", "", true);
		for (let i = 0; i < 3; i++) { window.press("w", "", true, true); }
	}

	test "the key that closes a tab, held down, keeps a tab with unsaved text, which closes when it is pressed again" {
		const own = new FakeOwnWindow();
		const { window } = new AppWindow(own.own());
		window.type("x");
		holdCloseKey(window);
		assert !own.mayClose() && own.asked.length == 1 && own.asked[0].startsWith("a.ms has unsaved changes"), `asked of: ${own.asked.join("|")}`;
		window.press("w", "", true);
		assert own.mayClose() && own.asked.length == 1, `asked of: ${own.asked.join("|")}`;
	}

	test "the key that closes the last tab, held down, leaves the window open until it is pressed again" {
		const own = new FakeOwnWindow();
		const { window } = new AppWindow(own.own());
		holdCloseKey(window);
		assert own.closes == 0, `closed ${own.closes} times`;
		holdCloseKey(window);
		assert own.closes == 1, `closed ${own.closes} times`;
	}

	test "the window's title names the file in front, marked while it has unsaved text, and the project once no tab is open" {
		const own = new FakeOwnWindow();
		const { window } = new AppWindow(own.own());
		window.type("xy");
		window.runFromPalette("save");
		window.runFromPalette("quick open");
		window.type("b.ms");
		window.press("Enter");
		window.type("z");
		window.runFromPalette("next tab");
		window.press("w", "", true);
		window.runFromPalette("save");
		window.press("w", "", true);
		const expected = ["a.ms", "a.ms ●", "a.ms", "b.ms", "b.ms ●", "a.ms", "b.ms ●", "b.ms", "/p"];
		assert own.titles.join("|") == expected.map((t: string): string => `medic ${t}`).join("|"), own.titles.join("|");
	}
}
