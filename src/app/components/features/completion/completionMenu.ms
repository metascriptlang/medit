import { NeonNode } from "../../../../../../neon/src/render/node";
import { Accessor } from "../../../../../../neon/src/core/signal";
import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../../neon/src/render/style";
import { Choice, Completion } from "../../../../model/assist/completion";
import { cellsOf, clipped } from "../../../../view/cells";
import { completionTone } from "../../../../view/kinds";
import { Look, useLook } from "../../../theme";
import { Box } from "../../ui/overlay";
import { PopupList } from "../../ui/popupList";
import { Row } from "../../content/lineRow";
import { matchedSpans } from "../../content/rowSpans";

export const MENU_ROWS: int32 = 12;
const MAX_COLUMNS: int32 = 60;

// The label's suffix after it: the detail when it says something the label does not.
function suffixOf(c: Completion): string {
	const detail = c.detail.split("\n")[0].trim();
	return detail.byteLength > 0 && detail != c.label ? ` ${detail}` : "";
}

// The columns the widest choice needs, the label and its suffix, up to the menu's limit.
export function menuColumns(items: Completion[], choices: Choice[]): int32 {
	let widest = 1;
	for (const choice of choices) {
		const c = items[choice.index];
		widest = Math.max(widest, cellsOf(c.label) + cellsOf(suffixOf(c)));
		if (widest >= MAX_COLUMNS) { return MAX_COLUMNS; }
	}
	return widest;
}

// A choice's label, its matched characters underlined, then the suffix muted, cut to `columns`.
export function completionRow(look: Look, c: Completion, positions: int32[], columns: int32): Row {
	const shift = c.label.byteIndexOf(c.filterText) as int32;
	const base: Style = c.deprecated
		? { color: look.muted, textDecorationLine: "line-through", textDecorationColor: look.muted }
		: { color: look.tone(completionTone(c.kind)) };
	const color = base.color as string;
	const matched: Style = { color, textDecorationLine: c.deprecated ? "underline line-through" : "underline", textDecorationColor: color };
	const spans: TextSpan[] = [];
	const used = matchedSpans(c.label, positions, shift, base, matched, spans);
	const suffix = clipped(suffixOf(c), columns - used);
	if (suffix.byteLength > 0) { spans.push({ text: suffix, style: { color: look.muted } }); }
	return { spans };
}

export function CompletionMenu(props: {
	shown: Accessor<boolean>;
	box: Accessor<Box>;
	capacity: Accessor<int32>;
	items: Accessor<Completion[]>;
	choices: Accessor<Choice[]>;
	selected: Accessor<int32>;
	columns: Accessor<int32>;
	top: Accessor<int32>;
}): NeonNode {
	const look = useLook();
	const row = (k: int32, columns: int32): Row => {
		const choice = props.choices()[k];
		return completionRow(look, props.items()[choice.index], choice.positions, columns);
	};
	return <PopupList
		shown={props.shown()}
		box={props.box()}
		capacity={props.capacity()}
		count={props.choices().length as int32}
		selected={props.selected()}
		columns={props.columns()}
		top={props.top()}
		row={row}
	/>;
}

when (testBuild) {
	import { createSignal } from "../../../../../../neon/src/core/signal";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { Tone } from "../../../../view/tone";
	import { DEFAULT_LOOK, MUTED, colorOf } from "../../../theme";
	import { mounted, textsIn } from "../../ui/testing";

	function item(label: string, detail: string, kind: int32, deprecated: boolean): Completion {
		return {
			label, detail, documentation: "", filterText: label, sortText: null, kind, deprecated,
			newText: label, replaceFrom: 0, replaceTo: 0, insertTo: null, at: 0, extra: [], extraAt: 0,
			resolved: true, raw: "",
		};
	}

	test "a row underlines the matched characters in the label's kind colour and mutes the detail" {
		const items = [item("console", "Console", 6, false), item("const", "const", 14, true)];
		const choices: Choice[] = [{ index: 0, positions: [0, 1, 3] }, { index: 1, positions: [] }];
		assert menuColumns(items, choices) == 15;
		const first = completionRow(DEFAULT_LOOK, items[0], choices[0].positions, 12).spans;
		assert first.length == 5;
		assert first[0].text == "co" && first[0].style.textDecorationLine == "underline";
		assert first[0].style.color == colorOf(Tone.Variable);
		assert first[1].text == "n" && first[1].style.textDecorationLine === null;
		assert first[2].text == "s" && first[3].text == "ole";
		assert first[4].text == " Con…" && first[4].style.color == MUTED;
		const second = completionRow(DEFAULT_LOOK, items[1], [], 12).spans;
		assert second.length == 1 && second[0].text == "const" && second[0].style.textDecorationLine == "line-through";
	}

	test "a menu shows the choices from the top it is given" {
		const items = [item("alpha", "", 6, false), item("beta", "", 3, false), item("gamma", "", 6, false)];
		const [selected, setSelected] = createSignal<int32>(0);
		const [top, setTop] = createSignal<int32>(0);
		const root = mounted(<CompletionMenu
			shown={true}
			box={{ x: 0, y: 0, width: 82, height: 42 }}
			capacity={2}
			items={items}
			choices={[{ index: 0, positions: [] }, { index: 1, positions: [] }, { index: 2, positions: [] }]}
			selected={selected()}
			columns={6}
			top={top()}
		/>);
		assert textsIn(root).join("|") == "alpha|beta";
		setSelected(2);
		setTop(1);
		flush();
		assert textsIn(root).join("|") == "beta|gamma";
	}
}
