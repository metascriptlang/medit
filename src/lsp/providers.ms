import { Edit } from "../model/core/document";
import { Completion } from "../model/assist/completion";
import { Provider } from "../model/assist/completer";
import { SignatureAsk, SignatureHelp, SignatureProvider } from "../model/assist/signatures";
import { Occurrence, OccurrenceProvider } from "../model/assist/occurrences";
import { Inlay, InlayProvider } from "../model/assist/inlays";
import { FormatProvider } from "../model/assist/format";
import { RenameProvider } from "../model/assist/rename";
import { Place, ReferenceProvider, Seek, nounOf } from "../model/assist/references";
import { ActionProvider, CodeAction } from "../model/assist/actions";
import { OutlineItem, SymbolProvider } from "../model/assist/outline";
import { ProjectSymbol, ProjectSymbolProvider } from "../model/assist/projectSymbols";
import { Session, refusalOf } from "./session";

export interface Waits {
	wait: (ms: int32, run: () => void) => int32;
	stopWaiting: (timer: int32) => void;
}

export function timers(): Waits {
	return {
		wait: (ms: int32, run: () => void): int32 => setTimeout(run, ms) as int32,
		stopWaiting: (timer: int32): void => { clearTimeout(timer); },
	};
}

function asked(session: Session | null, ask: (s: Session) => int32): int32 {
	return session === null ? -1 : ask(session as Session);
}

function canceller(session: Session | null): (id: int32) => void {
	return (id: int32): void => { if (session !== null) { (session as Session).cancel(id); } };
}

export function completionProvider(session: Session | null): Provider {
	return {
		ask: (offset: int32, trigger: string | null, done: (items: Completion[], incomplete: boolean) => void): int32 =>
			asked(session, (s: Session): int32 => s.completion(offset, trigger, done)),
		resolve: (item: Completion, done: (resolved: Completion) => void): boolean =>
			asked(session, (s: Session): int32 => s.resolveCompletion(item, done)) >= 0,
		cancel: canceller(session),
		triggers: (): string[] => session === null ? [] : (session as Session).completionTriggers(),
	};
}

export function signatureProvider(session: Session | null, waits: Waits, busy: () => boolean): SignatureProvider {
	return {
		ask: (q: SignatureAsk, done: (help: SignatureHelp | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.signatureHelp(q, done)),
		cancel: canceller(session),
		wait: waits.wait,
		stopWaiting: waits.stopWaiting,
		busy,
		triggers: (): string[] => session === null ? [] : (session as Session).signatureTriggers(),
	};
}

export function occurrenceProvider(session: Session | null, waits: Waits): OccurrenceProvider {
	return {
		ask: (offset: int32, done: (found: Occurrence[] | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.documentHighlight(offset, done)),
		cancel: canceller(session),
		wait: waits.wait,
		stopWaiting: waits.stopWaiting,
	};
}

export function inlayProvider(session: Session | null, waits: Waits): InlayProvider {
	return {
		ask: (from: int32, to: int32, done: (found: Inlay[] | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.inlayHints(from, to, done)),
		cancel: canceller(session),
		wait: waits.wait,
		stopWaiting: waits.stopWaiting,
	};
}

export function formatProvider(session: Session | null, waits: Waits, indent: () => string): FormatProvider {
	return {
		format: (range: [int32, int32] | null, done: (edits: Edit[] | null, error: string | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.format(range, indent(), done)),
		cancel: canceller(session),
		wait: waits.wait,
		stopWaiting: waits.stopWaiting,
	};
}

export function renameProvider(session: Session | null): RenameProvider {
	return {
		prepares: (): boolean => session !== null && (session as Session).prepares(),
		prepare: (offset: int32, done: (range: [int32, int32] | null, error: string | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.prepareRename(offset, done)),
		rename: (offset: int32, name: string, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.rename(offset, name, done)),
		cancel: canceller(session),
	};
}

export function referenceProvider(session: Session | null): ReferenceProvider {
	return {
		ask: (seek: Seek, offset: int32, done: (found: Place[] | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.locate(seek, offset, done)),
		cancel: canceller(session),
		refusal: (seek: Seek): string => refusalOf(session, `does not find ${nounOf(seek)}`),
	};
}

export function actionProvider(session: Session | null): ActionProvider {
	return {
		ask: (from: int32, to: int32, done: (found: CodeAction[] | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.codeActions(from, to, done)),
		apply: (action: CodeAction, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.applyAction(action, done)),
		cancel: canceller(session),
	};
}

export function outlineProvider(session: Session | null): SymbolProvider {
	return {
		ask: (done: (found: OutlineItem[] | null) => void): int32 => asked(session, (s: Session): int32 => s.documentSymbols(done)),
		cancel: canceller(session),
	};
}

export function projectSymbolProvider(session: Session | null): ProjectSymbolProvider {
	return {
		ask: (query: string, done: (found: ProjectSymbol[] | null) => void): int32 =>
			asked(session, (s: Session): int32 => s.workspaceSymbols(query, done)),
		cancel: canceller(session),
		refusal: (): string => refusalOf(session, "does not find symbols across the project"),
	};
}

when (testBuild) {
	import { Document } from "../model/core/document";
	import { SignatureTrigger } from "../model/assist/signatures";
	import { SERVES_ALL, initialized } from "./testing";
	import { Editor } from "../model/core/editor";
	import { Completer } from "../model/assist/completer";
	import { SignatureHelper } from "../model/assist/signatures";
	import { Occurrences } from "../model/assist/occurrences";
	import { InlayHints } from "../model/assist/inlays";
	import { Renamer } from "../model/assist/rename";
	import { References } from "../model/assist/references";
	import { placesHeld } from "../model/testing";

	class Clock {
		waiting: int32[] = [];
		stopped: int32[] = [];

		waits(): Waits {
			return {
				wait: (ms: int32, run: () => void): int32 => {
					this.waiting.push(ms);
					return this.waiting.length as int32;
				},
				stopWaiting: (timer: int32): void => { this.stopped.push(timer); },
			};
		}
	}

	test "with no session every question is refused, nothing is cancelled and the refusals name the missing server" {
		const clock = new Clock();
		const completion = completionProvider(null);
		assert completion.ask(0, null, (items: Completion[], incomplete: boolean): void => {}) == -1;
		const item: Completion = {
			label: "x", detail: "", documentation: "", filterText: "x", sortText: null, kind: 0, deprecated: false,
			newText: "x", replaceFrom: 0, replaceTo: 0, insertTo: null, at: 0, extra: [], extraAt: 0, resolved: false,
			asIs: false, raw: "{}",
		};
		assert !completion.resolve(item, (c: Completion): void => {});
		assert completion.triggers().length == 0;
		completion.cancel(3);
		const signatures = signatureProvider(null, clock.waits(), (): boolean => true);
		assert signatures.busy() && signatures.triggers().length == 0;
		const ask: SignatureAsk = { offset: 0, trigger: SignatureTrigger.Invoked, character: null, shown: null };
		assert signatures.ask(ask, (h: SignatureHelp | null): void => {}) == -1;
		assert occurrenceProvider(null, clock.waits()).ask(0, (o: Occurrence[] | null): void => {}) == -1;
		assert inlayProvider(null, clock.waits()).ask(0, 1, (i: Inlay[] | null): void => {}) == -1;
		assert formatProvider(null, clock.waits(), (): string => "\t").format(null, (e: Edit[] | null, x: string | null): void => {}) == -1;
		const rename = renameProvider(null);
		assert !rename.prepares() && rename.prepare(0, (r: [int32, int32] | null, x: string | null): void => {}) == -1;
		assert referenceProvider(null).refusal(Seek.Definitions) == "no language server for this file";
		assert actionProvider(null).ask(0, 0, (a: CodeAction[] | null): void => {}) == -1;
		assert outlineProvider(null).ask((o: OutlineItem[] | null): void => {}) == -1;
		assert projectSymbolProvider(null).refusal() == "no language server for this file";
	}

	test "a session's providers ask its server, cancel through it and wait on the clock they are given" {
		const [server, wire] = initialized(SERVES_ALL);
		const session = new Session(server, "msc lsp", new Document("ab\n"), "file:///a.ms", "metascript", (): string => "", (s: Session): void => {});
		const completion = completionProvider(session);
		const id = completion.ask(2, null, (items: Completion[], incomplete: boolean): void => {});
		assert id > 0 && wire.last().includes("\"method\":\"textDocument/completion\"");
		assert completion.triggers().length == 1 && completion.triggers()[0] == ".";
		completion.cancel(id);
		assert wire.last().includes("\"method\":\"$/cancelRequest\"") && wire.last().includes(`"id":${id}`);
		const clock = new Clock();
		const occurrences = occurrenceProvider(session, clock.waits());
		assert occurrences.wait(250, (): void => {}) == 1 && clock.waiting[0] == 250;
		occurrences.stopWaiting(1);
		assert clock.stopped.length == 1 && clock.stopped[0] == 1;
		let indent = "  ";
		const format = formatProvider(session, clock.waits(), (): string => indent);
		indent = "\t";
		assert format.format(null, (e: Edit[] | null, x: string | null): void => {}) > 0;
		assert wire.last().includes("\"insertSpaces\":false");
		assert renameProvider(session).prepares();
		assert referenceProvider(session).refusal(Seek.TypeDefinitions) == "msc lsp does not find type definitions";
		assert projectSymbolProvider(session).refusal() == "msc lsp does not find symbols across the project";
	}

	test "questions cancelled before their answer, by the next one or with their pane, leave no place in the text" {
		const [server, wire] = initialized(SERVES_ALL);
		const editor = new Editor(new Document("ab(ab)\n"));
		const doc = editor.doc;
		const session = new Session(server, "msc lsp", doc, "file:///a.ms", "metascript", (): string => "", (s: Session): void => {});
		const atOnce: Waits = {
			wait: (ms: int32, run: () => void): int32 => {
				run();
				return -1;
			},
			stopWaiting: (timer: int32): void => {},
		};
		const quiet = (): void => {};
		const tell = (m: string): void => {};
		const completer = new Completer(editor, completionProvider(session), quiet);
		const signer = new SignatureHelper(editor, signatureProvider(session, atOnce, (): boolean => false), quiet);
		const occurrences = new Occurrences(editor, occurrenceProvider(session, atOnce), quiet);
		const hints = new InlayHints(doc, inlayProvider(session, atOnce), tell, quiet);
		const renamer = new Renamer(editor, renameProvider(session), tell, quiet);
		const references = new References(editor, referenceProvider(session), tell, quiet, (p: Place): string | null => null, (from: int32, to: int32): void => {});
		hints.toggle();
		for (let i = 0; i < 3; i++) {
			editor.replaceSelections("a");
			completer.update(null);
			completer.hide();
			signer.invoke();
			occurrences.moved();
			hints.visible(0, doc.length());
			renamer.start();
			references.find(Seek.References);
		}
		completer.update(null);
		completer.dispose();
		signer.dispose();
		occurrences.dispose();
		hints.dispose();
		renamer.dispose();
		references.dispose();
		const count = (method: string): int32 => wire.sent.filter((m: string): boolean => m.includes(`"method":"${method}"`)).length as int32;
		assert count("textDocument/completion") == 4 && count("textDocument/signatureHelp") == 3 && count("textDocument/documentHighlight") == 3;
		assert count("textDocument/inlayHint") == 4 && count("textDocument/prepareRename") == 3 && count("textDocument/references") == 3;
		assert count("$/cancelRequest") == 20;
		assert placesHeld(doc) == 0;
	}
}
