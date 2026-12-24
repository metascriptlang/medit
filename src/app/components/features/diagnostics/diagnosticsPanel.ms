import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Accessor, accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { View } from "../../../../../../neon/src/components/primitives";
import { Problem, Severity } from "../../../../model/assist/diagnostics";
import { MenuMove } from "../../../../model/lists/menu";
import { Groups } from "../../../../model/lists/groupedRows";
import { FileProblems, ProblemList, firstLine, problemList } from "../../../../model/assist/problems";
import { ListKey, listKeyOf, moveOf } from "../../../../input/listKeys";
import { keyPress, useKeys } from "../../../keys";
import { FOREGROUND, GAP, MUTED, severityColor, useLook } from "../../../theme";
import { GroupList } from "../../ui/groupList";
import { Panel } from "../../ui/panel";
import { LineRow, Row } from "../../content/lineRow";
import { fitted, headerRow } from "../../content/rowSpans";

export const DIAGNOSTICS_ROWS: int32 = 10;

const NO_PROBLEMS: ProblemList = { groups: new Groups<Problem>([], []), tally: { errors: 0, warnings: 0 } };

export function problemRow(p: Problem, columns: int32): Row {
	return fitted([
		{ text: `  ${p.line + 1}:${p.character + 1} `, style: { color: MUTED } },
		{ text: p.severity == Severity.Error ? "error" : "warning", style: { color: severityColor(p.severity) } },
		{ text: ` ${firstLine(p.message).replaceAll("\t", " ")}`, style: { color: FOREGROUND } },
	], columns);
}

function counted(n: int32, what: string): string {
	return `${n} ${what}${n == 1 ? "" : "s"}`;
}

export function diagnosticsNote(list: ProblemList): string {
	if (list.groups.count == 0) { return "no problems"; }
	return `${counted(list.tally.errors, "error")} · ${counted(list.tally.warnings, "warning")}`;
}

// The errors and warnings of every file a server reported, listed while the panel is open; the
// list is taken again each time it opens and each time `files` changes.
export function DiagnosticsPanel(props: {
	open: Accessor<boolean>;
	files: Accessor<FileProblems[]>;
	shown: (uri: string) => string;
	onOpen: (uri: string, p: Problem) => void;
	onClose: () => void;
}): NeonNode {
	const look = useLook();
	const keys = useKeys();
	const list = createMemo<ProblemList>((): ProblemList => props.open() ? problemList(props.files(), props.shown) : NO_PROBLEMS);
	const [picked, setPicked] = createSignal<int32>(-1);
	const selected = createMemo<int32>((): int32 => {
		const count = list().groups.count;
		return count == 0 ? -1 : Math.max(0, Math.min(picked(), count - 1));
	});
	const openAt = (k: int32): void => {
		if (k < 0) { return; }
		const g = list().groups;
		props.onOpen(g.keyOf(k), g.item(k));
	};
	const key = (e: NeonEvent): void => {
		const k = listKeyOf(keyPress(e, keys).key);
		if (k === null) { return; }
		match (k as ListKey) {
			ListKey.Cancel => { props.onClose(); }
			ListKey.Confirm => { openAt(selected()); }
			_ => { setPicked(list().groups.moved(selected(), moveOf(k as ListKey) as MenuMove)); }
		}
	};
	const problems = GroupList<Problem>({
		groups: accessor((): Groups<Problem> => list().groups),
		selected,
		capacity: accessor((): int32 => DIAGNOSTICS_ROWS),
		header: (uri: string, count: int32, columns: int32): Row => headerRow(look, props.shown(uri), count, columns),
		item: problemRow,
		onPick: (k: int32): void => {
			setPicked(k);
			openAt(k);
		},
	});
	return <Panel shown={props.open()} onKeyDown={key}>
		<View style={{ marginBottom: GAP }}>
			<LineRow row={{ spans: [{ text: diagnosticsNote(list()), style: { color: MUTED } }] }} />
		</View>
		{problems}
	</Panel>;
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { neonEvent } from "../../../../../../neon/src/render/event";
	import { TextSpan } from "../../../../../../neon/src/render/hostTypes";
	import { Style } from "../../../../../../neon/src/render/style";
	import { fireEventWith } from "../../../../../../neon/src/render/host";
	import { mounted, textsIn } from "../../ui/testing";

	function textOf(r: Row): string {
		let out = "";
		for (const s of r.spans) { out += s.text; }
		return out;
	}

	function problem(line: int32, character: int32, severity: Severity, message: string): Problem {
		return { line, character, endLine: line, endCharacter: character + 1, severity, message, source: "", unnecessary: false, raw: "" };
	}

	function filesOf(): FileProblems[] {
		return [
			{ uri: "b.ms", problems: [problem(2, 0, Severity.Warning, "unused")] },
			{ uri: "a.ms", problems: [problem(4, 18, Severity.Error, "bad type\nmore"), problem(0, 0, Severity.Warning, "w")] },
		];
	}

	function keyDown(key: string): NeonEvent {
		return { ...neonEvent("keydown"), key };
	}

	test "a problem row shows line:col, its severity, and the first line of its message" {
		const r = problemRow(problem(4, 18, Severity.Error, "bad type\nmore"), 30);
		assert textOf(r) == "  5:19 error bad type" + " ".repeat(9);
		const tone = r.spans.filter((s: TextSpan): boolean => s.text == "error");
		assert tone.length == 1 && (tone[0].style as Style).color == severityColor(Severity.Error);
		assert textOf(problemRow(problem(0, 0, Severity.Warning, "a long message here"), 16)) == "  1:1 warning a…";
	}

	test "the note counts errors and warnings" {
		assert diagnosticsNote(problemList(filesOf(), (uri: string): string => uri)) == "1 error · 2 warnings";
		assert diagnosticsNote(problemList([], (uri: string): string => uri)) == "no problems";
	}

	test "the panel lists problems under their files, keeps its selection in the list and opens the selected one" {
		const [open, setOpen] = createSignal<boolean>(true, { equals: false });
		const [files, setFiles] = createSignal<FileProblems[]>(filesOf());
		const opened: string[] = [];
		let closed = 0;
		const root = mounted(<DiagnosticsPanel
			open={open()}
			files={files()}
			shown={(uri: string): string => uri}
			onOpen={(uri: string, p: Problem): void => { opened.push(`${uri}:${p.line}`); }}
			onClose={(): void => { closed += 1; }}
		/>);
		const panel = root.children[0];
		const layout: NeonEvent = { ...neonEvent("layout"), width: 200 };
		fireEventWith(panel.children[1], "onLayout", layout);
		flush();
		const shown = textsIn(root);
		assert shown[0] == "1 error · 2 warnings" && shown[1].startsWith("a.ms  2") && shown[2].startsWith("  1:1 warning") && shown[4].startsWith("b.ms  1");
		for (const k of ["PageDown", "Enter"]) {
			fireEventWith(panel, "onKeyDown", keyDown(k));
			flush();
		}
		assert opened.join(" ") == "b.ms:2";
		setFiles([{ uri: "a.ms", problems: [problem(0, 0, Severity.Error, "e")] }]);
		flush();
		fireEventWith(panel, "onKeyDown", keyDown("Enter"));
		assert opened[1] == "a.ms:0" && textsIn(root)[0] == "1 error · 0 warnings";
		fireEventWith(panel, "onKeyDown", keyDown("Escape"));
		assert closed == 1;
	}
}
