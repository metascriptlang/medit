import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor, createSignal, untrack } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { createEffect, onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { ProjectSymbol, ProjectSymbolProvider, ProjectSymbols, kindName } from "../../../../model/assist/projectSymbols";
import { MenuMove } from "../../../../model/lists/menu";
import { shownUri } from "../../../../model/workspace/disk";
import { usePlatform } from "../../../platform";
import { useNotices } from "../../../services/notices";
import { useGrid } from "../../ui/grid";
import { Picker } from "../../ui/picker";
import { tracked } from "../../ui/tracked";
import { listedBox } from "../quickOpen/quickOpenPicker";
import { MUTED, colorOf } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";
import { symbolTone } from "../../../../view/kinds";
import { matchedSpans } from "../../content/rowSpans";

export function symbolRow(s: ProjectSymbol, positions: int32[], path: string, columns: int32): Row {
	const color = colorOf(symbolTone(s.kind));
	const base: Style = { color };
	const matched: Style = { color, textDecorationLine: "underline", textDecorationColor: color };
	const muted: Style = { color: MUTED };
	const spans: TextSpan[] = [];
	let used = matchedSpans(clipped(s.name, columns), positions, 0, base, matched, spans);
	const rest = ` ${kindName(s.kind)}  ${path}:${s.line + 1}`;
	if (used + 2 <= columns) {
		const shown = clipped(rest, columns - used);
		spans.push({ text: shown, style: muted });
		used += cellsOf(shown);
	}
	if (used < columns) { spans.push({ text: " ".repeat(columns - used), style: muted }); }
	return { spans };
}

export function projectSymbolRow(symbols: ProjectSymbols, pathOf: (uri: string) => string, k: int32, columns: int32): Row {
	const listed = symbols.rows()[k];
	const s = symbols.symbol(listed.index);
	return symbolRow(s, listed.positions, pathOf(s.uri), columns);
}

// The symbols the server finds across the project for what is typed, the project's own first.
// It closes itself when the server cannot be asked.
export function ProjectSymbolPicker(props: {
	provider: Accessor<ProjectSymbolProvider>;
	width: Accessor<float64>;
	height: Accessor<float64>;
	onPick: (s: ProjectSymbol) => void;
	onClose: () => void;
}): NeonNode {
	const disk = usePlatform().disk;
	const notices = useNotices();
	const grid = useGrid();
	const [seen, see] = createSignal<int32>(0, { equals: false });
	const provider = untrack<ProjectSymbolProvider>((): ProjectSymbolProvider => props.provider());
	let changed = (): void => { see(0); };
	const model = new ProjectSymbols((uri: string): boolean => disk.inProject(uri), notices.tell, (): void => { changed(); });
	const shown = createMemo<boolean>((): boolean => tracked(seen, (): boolean => model.shown()));
	onSettled((): Cleanup | null => {
		model.open(provider);
		if (!model.shown()) { props.onClose(); }
		return (): void => {
			changed = (): void => {};
			model.close();
		};
	});
	createEffect<boolean>(
		(prev: boolean | null): boolean => shown(),
		(on: boolean, prev: boolean | null): Cleanup | null => {
			if (prev === true && !on) { props.onClose(); }
			return null;
		},
	);
	const total = createMemo<int32>((): int32 => tracked(seen, (): int32 => model.rows().length as int32));
	const pick = (): void => {
		const picked = model.confirm();
		props.onClose();
		if (picked !== null) { props.onPick(picked as ProjectSymbol); }
	};
	return <Picker
		placeholder="symbol"
		shown={shown()}
		box={listedBox(total(), props.width(), props.height(), grid())}
		count={total()}
		selected={tracked(seen, (): int32 => model.selected)}
		row={(k: int32, columns: int32): Row => {
			seen();
			return projectSymbolRow(model, (uri: string): string => shownUri(disk, uri), k, columns);
		}}
		onQuery={(text: string): void => { model.query(text); }}
		onMove={(m: MenuMove): void => { model.move(m); }}
		onConfirm={pick}
		onCancel={props.onClose}
	/>;
}

when (testBuild) {
	import { Tone } from "../../../../view/tone";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
	import { MockNode, fireEventWith } from "../../../../../../neon/src/render/host";
	import { Platform, PlatformContext } from "../../../platform";
	import { NoticeContext, createNotices } from "../../../services/notices";
	import { Clip } from "../../../../commands/index";
	import { MemoryDisk } from "../../../../model/workspace/testing";
	import { mounted, textsIn } from "../../ui/testing";

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	function symbolsMounted(provider: ProjectSymbolProvider, picked: string[], told: string[], closed: int32[]): MockNode {
		const platform: Platform = { disk: new MemoryDisk().disk(), clip: NO_CLIP, fail: (m: string): void => {}, link: null, rootUri: null, processId: null };
		const notices = createNotices((m: string): boolean => false);
		createEffect<string>((prev: string | null): string => notices.notice(), (m: string, prev: string | null): Cleanup | null => {
			if (m.byteLength > 0) { told.push(m); }
			return null;
		});
		return mounted(<PlatformContext value={platform}>
			<NoticeContext value={notices}>
				<ProjectSymbolPicker
					provider={provider}
					width={1000}
					height={400}
					onPick={(s: ProjectSymbol): void => { picked.push(`${s.name} ${s.uri}`); }}
					onClose={(): void => { closed[0] = closed[0] + 1; }}
				/>
			</NoticeContext>
		</PlatformContext>);
	}

	test "the symbol picker lists the server's answer with the project's symbols first and gives the one picked" {
		let answer: (found: ProjectSymbol[] | null) => void = (found: ProjectSymbol[] | null): void => {};
		const cancelled: int32[] = [];
		const provider: ProjectSymbolProvider = {
			ask: (query: string, done: (found: ProjectSymbol[] | null) => void): int32 => {
				answer = done;
				return 7;
			},
			cancel: (id: int32): void => { cancelled.push(id); },
			refusal: (): string => "refused",
		};
		const picked: string[] = [];
		const closed: int32[] = [0];
		const root = symbolsMounted(provider, picked, [], closed);
		answer([
			{ name: "Shape", kind: 23, container: "", uri: "file:///lib/shape.h", line: 1, character: 0 },
			{ name: "Shade", kind: 12, container: "", uri: "file:///p/shade.ms", line: 2, character: 0 },
		]);
		flush();
		const texts = textsIn(root).map((t: string): string => t.trimEnd());
		assert texts.join("|") == "Shade function  shade.ms:3|Shape struct  file:///lib/shape.h:2";
		const field = root.children[0].children[0] as MockNode;
		const enter: NeonEvent = { ...neonEvent("keydown"), key: "Enter" };
		fireEventWith(field, "onKeyDown", enter);
		assert picked.join("|") == "Shade file:///p/shade.ms" && closed[0] == 1;
	}

	test "the symbol picker closes itself and says why when the server cannot be asked" {
		const provider: ProjectSymbolProvider = {
			ask: (query: string, done: (found: ProjectSymbol[] | null) => void): int32 => -1,
			cancel: (id: int32): void => {},
			refusal: (): string => "no language server for this file",
		};
		const told: string[] = [];
		const closed: int32[] = [0];
		const root = symbolsMounted(provider, [], told, closed);
		assert closed[0] == 1 && told.join("|") == "no language server for this file" && textsIn(root).length == 0;
	}

	function textOf(r: Row): string {
		let out = "";
		for (const s of r.spans) { out += s.text; }
		return out;
	}

	test "a symbol row shows the name in its kind's colour, then its kind and place muted, cut to the columns" {
		const s: ProjectSymbol = { name: "Shape", kind: 23, container: "", uri: "file:///p/s.h", line: 4, character: 0 };
		const r = symbolRow(s, [0, 2], "s.h", 30);
		assert textOf(r) == "Shape struct  s.h:5" + " ".repeat(11);
		assert r.spans[0].text == "S" && r.spans[0].style.textDecorationLine == "underline" && r.spans[0].style.color == colorOf(Tone.Type);
		assert r.spans[1].text == "h" && r.spans[1].style.textDecorationLine === undefined;
		assert textOf(symbolRow(s, [], "src/geometry/shapes.h", 16)) == "Shape struct  s…";
	}
}
