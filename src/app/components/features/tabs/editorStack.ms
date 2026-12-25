import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor, accessor } from "../../../../../../neon/src/core/signal";
import { ForKeyedBy } from "../../../../../../neon/src/macros/ui/flow";
import { usePlatform } from "../../../platform";
import { Documents, Item } from "../../../services/documents";
import { useWorkspace } from "../../../services/workspace";
import { EditorPane } from "../editor/editorPane";

// A pane per open file, kept while its tab is open; only the active one shows.
export function EditorStack(props: {
	documents: Documents;
	focusAsked: Accessor<int32>;
	quiet: Accessor<boolean>;
}): NeonNode {
	const platform = usePlatform();
	const workspace = useWorkspace();
	const docs = props.documents;
	return ForKeyedBy<string, string>({
		each: docs.keys,
		keyed: (k: string): string => k,
		children: (k: Accessor<string>): NeonNode => {
			const item: Item = docs.item(k());
			const key = item.file.key;
			return <EditorPane
				editor={item.file.editor}
				path={platform.disk.shown(key)}
				syntax={item.syntax}
				clip={platform.clip}
				save={(text: string): string | null => docs.bench.save(key, text)}
				fail={platform.fail}
				session={item.session}
				serverNote={item.serverNote}
				workspace={workspace}
				active={docs.active() == key}
				focusAsked={props.focusAsked()}
				quiet={props.quiet()}
				reveal={item.reveal()}
				onRevealed={(): void => { item.revealAt(-1); }}
				told={item.told()}
			/>;
		},
	});
}

when (testBuild) {
	import { createSignal } from "../../../../../../neon/src/core/signal";
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { Clip } from "../../../../commands/index";
	import { noWorkspace } from "../../../../model/workspace/workspace";
	import { MemoryDisk } from "../../../../model/workspace/testing";
	import { Platform, PlatformContext } from "../../../platform";
	import { WorkspaceContext } from "../../../services/workspace";
	import { mounted } from "../../ui/testing";
	import { MockNode, fireEventWith } from "../../../../../../neon/src/render/host";
	import { neonEvent } from "../../../../../../neon/src/render/event";
	import { Syntax } from "../../../../syntax/syntax";

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	function isFreed(item: Item): boolean {
		try {
			(item.syntax as Syntax).sync(item.file.editor.doc);
		} catch (e) {
			return true;
		}
		return false;
	}

	test "the stack shows one pane, the active file's, and none once every file is closed" {
		const fake = new MemoryDisk();
		fake.put("a.ms", "alpha\n", "1");
		fake.put("b.ms", "bravo\n", "1");
		const platform: Platform = { disk: fake.disk(), clip: NO_CLIP, fail: (m: string): void => {}, link: null, rootUri: null, processId: null };
		const [docs, dispose] = createRoot<[Documents, () => void]>((d: () => void): [Documents, () => void] =>
			[new Documents(platform, null, (): void => {}), d]);
		assert docs.bench.open("a.ms") === null && docs.bench.open("b.ms") === null;
		const [asked, _ask] = createSignal<int32>(0);
		const root = mounted(<PlatformContext value={platform}>
			<WorkspaceContext value={noWorkspace()}>
				<EditorStack documents={docs} focusAsked={asked()} quiet={false} />
			</WorkspaceContext>
		</PlatformContext>);
		const panes = (): int32 => root.children.filter((c: MockNode): boolean => c.tag == "view").length as int32;
		assert panes() == 1;
		docs.bench.activateTab(0);
		flush();
		assert panes() == 1;
		docs.bench.close("a.ms");
		docs.bench.close("b.ms");
		flush();
		assert panes() == 0 && docs.keys().length == 0;
		dispose();
	}

	test "a closed file's parser is freed once its pane is gone, and an open one's with the documents" {
		const fake = new MemoryDisk();
		fake.put("a.ms", "let a = 1;\n", "1");
		fake.put("b.ms", "let b = 1;\n", "1");
		const platform: Platform = { disk: fake.disk(), clip: NO_CLIP, fail: (m: string): void => {}, link: null, rootUri: null, processId: null };
		const [docs, dispose] = createRoot<[Documents, () => void]>((d: () => void): [Documents, () => void] =>
			[new Documents(platform, "b.ms", (): void => {}), d]);
		assert docs.bench.open("a.ms") === null;
		const root = mounted(<PlatformContext value={platform}>
			<WorkspaceContext value={noWorkspace()}>
				<EditorStack documents={docs} focusAsked={0} quiet={false} />
			</WorkspaceContext>
		</PlatformContext>);
		const pane = root.children.filter((c: MockNode): boolean => c.tag == "view")[0];
		fireEventWith(pane.children[0], "onLayout", { ...neonEvent("layout"), width: 400, height: 200 });
		flush();
		const a = docs.item("a.ms");
		const b = docs.item("b.ms");
		a.file.editor.replaceSelections("const c = 2; ");
		docs.bench.close("a.ms");
		docs.bench.close("a.ms");
		assert docs.keys().length == 2 && !isFreed(a);
		flush();
		assert docs.keys().join(",") == "b.ms" && isFreed(a) && !isFreed(b);
		dispose();
		assert isFreed(b);
	}
}
