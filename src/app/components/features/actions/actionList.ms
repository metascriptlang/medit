import { CodeAction } from "../../../../model/assist/actions";
import { Look } from "../../../theme";
import { Row } from "../../content/lineRow";
import { cellsOf, clipped } from "../../../../view/cells";

const MAX_COLUMNS: int32 = 80;

export function actionColumns(actions: CodeAction[]): int32 {
	let widest = 1;
	for (const a of actions) { widest = Math.max(widest, cellsOf(a.title)); }
	return Math.min(MAX_COLUMNS, widest);
}

export function actionRow(look: Look, action: CodeAction, columns: int32): Row {
	return { spans: [{ text: clipped(action.title, columns), style: { color: look.foreground } }] };
}

when (testBuild) {
	import { DEFAULT_LOOK } from "../../../theme";

	test "the list is as wide as its longest title, up to a limit, and rows clip to it" {
		const long = "x".repeat(100);
		const actions: CodeAction[] = [
			{ title: "Fix", kind: "quickfix", preferred: true, raw: "" },
			{ title: long, kind: "", preferred: false, raw: "" },
		];
		assert actionColumns(actions.slice(0, 1)) == 3 && actionColumns(actions) == 80;
		assert cellsOf(actionRow(DEFAULT_LOOK, actions[1], 80).spans[0].text) == 80;
	}
}
