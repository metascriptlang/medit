import { Command, CommandTable } from "./context";
import { addCaseAndSortCommands } from "./caseAndSort";
import { addClipboardCommands } from "./clipboard";
import { addCommentCommands } from "./comments";
import { addCursorCommands } from "./cursors";
import { addDelegatedCommands } from "./delegated";
import { addFoldingCommands } from "./folding";
import { addHistoryCommands } from "./history";
import { addLineCommands } from "./lines";
import { addMotionCommands } from "./motions";
import { addTypingCommands } from "./typing";

export { Clip, Command, Context } from "./context";
export { insertText } from "./typing";
export { paste } from "./clipboard";
export { Gesture, drag, press } from "./gestures";

export function commands(): CommandTable {
	const table: CommandTable = new Map<string, Command>();
	addMotionCommands(table);
	addCursorCommands(table);
	addTypingCommands(table);
	addLineCommands(table);
	addCommentCommands(table);
	addCaseAndSortCommands(table);
	addClipboardCommands(table);
	addHistoryCommands(table);
	addFoldingCommands(table);
	addDelegatedCommands(table);
	return table;
}

when (testBuild) {
	import { completionKeymap, defaultKeymap, signatureKeymap } from "../input/keymap";

	test "every binding names a command" {
		const table = commands();
		const missing: string[] = [];
		for (const name of [...defaultKeymap().commands(), ...completionKeymap().commands(), ...signatureKeymap(true).commands()]) {
			if (!table.has(name)) { missing.push(name); }
		}
		assert missing.length == 0;
	}
}
