import { Accessor } from "../../../../../../neon/src/core/signal";
import { Editor } from "../../../../model/core/editor";
import { Edit } from "../../../../model/core/document";
import { Completer } from "../../../../model/assist/completer";
import { SignatureHelper } from "../../../../model/assist/signatures";
import { Occurrences } from "../../../../model/assist/occurrences";
import { InlayHints } from "../../../../model/assist/inlays";
import { Formatter } from "../../../../model/assist/format";
import { RenameProvider, Renamer } from "../../../../model/assist/rename";
import { Place, References } from "../../../../model/assist/references";
import { CodeActions } from "../../../../model/assist/actions";
import { Outline } from "../../../../model/assist/outline";
import { Session } from "../../../../lsp/session";
import {
	actionProvider,
	completionProvider,
	formatProvider,
	inlayProvider,
	occurrenceProvider,
	outlineProvider,
	referenceProvider,
	renameProvider,
	signatureProvider,
} from "../../../../lsp/providers";
import { createWaits } from "../../ui/timers";
import { createVersion } from "../../ui/tracked";

// The language assists of one editor, each with a version its change callback counts.
export interface Assists {
	completer: Completer;
	completions: Accessor<int32>;
	signer: SignatureHelper;
	signs: Accessor<int32>;
	occurrences: Occurrences;
	occurrencesSeen: Accessor<int32>;
	hints: InlayHints;
	hintsSeen: Accessor<int32>;
	formatter: Formatter;
	renamer: Renamer;
	renames: Accessor<int32>;
	references: References;
	actions: CodeActions;
	lists: Accessor<int32>;
	outline: Outline;
	outlines: Accessor<int32>;
}

export function createAssists(
	editor: Editor,
	session: Session | null,
	tell: (message: string) => void,
	away: (p: Place) => string | null,
	jump: (from: int32, to: int32) => void,
): Assists {
	const waits = createWaits();
	const [completions, completed] = createVersion();
	const [signs, signed] = createVersion();
	const [occurrencesSeen, occurrencesChanged] = createVersion();
	const [hintsSeen, hintsChanged] = createVersion();
	const [renames, renamed] = createVersion();
	const [lists, listed] = createVersion();
	const [outlines, outlined] = createVersion();
	const completer = new Completer(editor, completionProvider(session), completed);
	const occurrences = new Occurrences(editor, occurrenceProvider(session, waits), occurrencesChanged);
	const asked = renameProvider(session);
	const renaming: RenameProvider = {
		prepares: asked.prepares,
		prepare: asked.prepare,
		rename: (offset: int32, name: string, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 =>
			asked.rename(offset, name, (edits: Edit[] | null, others: int32, error: string | null): void => {
				done(edits, others, error);
				occurrences.moved();
			}),
		cancel: asked.cancel,
	};
	return {
		completer,
		completions,
		signer: new SignatureHelper(editor, signatureProvider(session, waits, (): boolean => completer.shown()), signed),
		signs,
		occurrences,
		occurrencesSeen,
		hints: new InlayHints(editor.doc, inlayProvider(session, waits), (message: string): void => {
			tell(message);
			hintsChanged();
		}, hintsChanged),
		hintsSeen,
		formatter: new Formatter(editor, formatProvider(session, waits, (): string => editor.indent), tell),
		renamer: new Renamer(editor, renaming, tell, renamed),
		renames,
		references: new References(editor, referenceProvider(session), tell, listed, away, jump),
		actions: new CodeActions(editor, actionProvider(session), tell, listed),
		lists,
		outline: new Outline(editor, outlineProvider(session), tell, outlined),
		outlines,
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";
	import { Document } from "../../../../model/core/document";
	import { Seek } from "../../../../model/assist/references";

	test "with no server, an assist that is asked tells why and counts the change" {
		const told: string[] = [];
		const editor = new Editor(new Document("let x = 1;\n"));
		const a = createRoot<Assists>((d: () => void): Assists => createAssists(
			editor,
			null,
			(message: string): void => { told.push(message); },
			(p: Place): string | null => null,
			(from: int32, to: int32): void => {},
		));
		a.references.find(Seek.References);
		a.outline.open();
		flush();
		assert told.length == 2 && told[0] == "no language server for this file";
		assert a.completions() == 0 && !a.completer.shown();
	}
}
