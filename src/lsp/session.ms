import { Document, Edit, TextRange } from "../model/core/document";
import { Diagnostic, Diagnostics, Problem } from "../model/assist/diagnostics";
import { Completion } from "../model/assist/completion";
import { SignatureAsk, SignatureHelp } from "../model/assist/signatures";
import { Occurrence } from "../model/assist/occurrences";
import { Place, Seek } from "../model/assist/references";
import { ProjectSymbol } from "../model/assist/projectSymbols";
import { OutlineItem } from "../model/assist/outline";
import { CodeAction } from "../model/assist/actions";
import { Inlay } from "../model/assist/inlays";
import { Server } from "./server";
import { applyAction, codeActions } from "./features/codeActions";
import { completion, resolve } from "./features/completion";
import { diagnosticsOf, placed } from "./features/diagnostics";
import { format } from "./features/format";
import { documentHighlight } from "./features/highlights";
import { hover } from "./features/hover";
import { inlayHints } from "./features/inlays";
import { Target, locate } from "./features/locate";
import { prepareRename, prepares, rename } from "./features/rename";
import { signatureHelp } from "./features/signatures";
import { documentSymbols, workspaceSymbols } from "./features/symbols";
import { sameFile } from "./protocol/uri";
import { positionOf } from "./protocol/position";

export interface Link {
	send: (bytes: string) => boolean;
	take: () => string;
	ended: () => boolean;
	stop: () => void;
	listen: (ready: () => void) => void;
}

export function refusalOf(session: Session | null, what: string): string {
	if (session === null) { return "no language server for this file"; }
	const s = session as Session;
	return s.ready() ? `${s.name} ${what}` : `${s.name} is not ready`;
}

type Applier = (edits: Edit[], others: int32) => string | null;

export class Session {
	readonly name: string;
	readonly uri: string;
	readonly diagnostics: Diagnostics = new Diagnostics();
	private server: Server;
	private doc: Document;
	private open: boolean = true;
	private shown: () => string;
	private forget: (s: Session) => void;
	private watchers: Map<int32, () => void> = new Map<int32, () => void>();
	private nextWatcher: int32 = 0;
	private appliers: Applier[] = [];

	constructor(server: Server, name: string, doc: Document, uri: string, languageId: string, shown: () => string, forget: (s: Session) => void) {
		this.server = server;
		this.name = name;
		this.doc = doc;
		this.uri = uri;
		this.shown = shown;
		this.forget = forget;
		server.open(doc, uri, languageId);
		server.applyEdits(doc, (edits: Edit[], others: int32): string | null => {
			const newest = this.appliers.length - 1;
			return newest < 0 ? "nothing applies edits yet" : this.appliers[newest](edits, others);
		});
	}

	changed(): void {
		for (const [id, watcher] of [...this.watchers]) {
			if (this.watchers.has(id)) { watcher(); }
		}
	}

	watch(handler: () => void): () => void {
		const id = this.nextWatcher;
		this.nextWatcher += 1;
		this.watchers.set(id, handler);
		return (): void => { this.watchers.delete(id); };
	}

	diagnosed(params: JsonValue): boolean {
		if (!this.open) { return false; }
		const found = diagnosticsOf(this.server.requests, this.doc, params);
		if (found === null) { return false; }
		this.diagnostics.replace(this.doc, found as Diagnostic[]);
		return true;
	}

	seed(problems: Problem[]): void {
		const found = placed(this.server.requests, this.doc, null, problems);
		if (found !== null) { this.diagnostics.replace(this.doc, found as Diagnostic[]); }
	}

	problems(): Problem[] {
		return this.diagnostics.all(this.doc).map((d: Diagnostic): Problem => {
			const start = this.doc.positionOf(d.from);
			const end = this.doc.positionOf(d.to);
			return {
				line: start.line,
				character: start.character,
				endLine: end.line,
				endCharacter: end.character,
				severity: d.severity,
				message: d.message,
				source: d.source,
				unnecessary: d.unnecessary,
				raw: d.raw,
			};
		});
	}

	ended(): void { this.diagnostics.replace(this.doc, []); }

	close(): void {
		if (!this.open) { return; }
		this.open = false;
		this.server.close(this.doc);
		this.diagnostics.replace(this.doc, []);
		this.forget(this);
	}

	status(): string { return this.shown(); }

	ready(): boolean { return this.open && this.server.ready(); }

	edited(): void { this.server.changed(this.doc); }

	saved(): void { this.server.saved(this.doc); }

	hover(offset: int32, done: (text: string, over: TextRange | null) => void): int32 {
		return hover(this.server.requests, this.doc, offset, done);
	}

	completion(offset: int32, trigger: string | null, done: (items: Completion[], incomplete: boolean) => void): int32 {
		return completion(this.server.requests, this.doc, offset, trigger, done);
	}

	resolveCompletion(item: Completion, done: (resolved: Completion) => void): int32 {
		return resolve(this.server.requests, this.doc, item, done);
	}

	completionTriggers(): string[] { return this.server.triggers("completionProvider", "triggerCharacters"); }

	signatureHelp(q: SignatureAsk, done: (help: SignatureHelp | null) => void): int32 {
		return signatureHelp(this.server.requests, this.doc, q, done);
	}

	signatureTriggers(): string[] {
		return this.server.triggers("signatureHelpProvider", "triggerCharacters")
			.concat(this.server.triggers("signatureHelpProvider", "retriggerCharacters"));
	}

	format(range: [int32, int32] | null, indent: string, done: (edits: Edit[] | null, error: string | null) => void): int32 {
		if (range === null) { return format(this.server.requests, this.doc, null, indent, done); }
		const [from, to] = range as [int32, int32];
		const span: TextRange = { from, to };
		return format(this.server.requests, this.doc, span, indent, done);
	}

	documentHighlight(offset: int32, done: (found: Occurrence[] | null) => void): int32 {
		return documentHighlight(this.server.requests, this.doc, offset, done);
	}

	workspaceSymbols(query: string, done: (found: ProjectSymbol[] | null) => void): int32 {
		return this.open ? workspaceSymbols(this.server.requests, query, done) : -1;
	}

	locate(seek: Seek, offset: int32, done: (found: Place[] | null) => void): int32 {
		return locate(this.server.requests, this.doc, offset, seek, (found: Target[] | null): void => {
			if (found === null) {
				done(null);
				return;
			}
			done((found as Target[]).map((t: Target): Place => ({
				uri: t.uri,
				line: t.range.start.line,
				character: t.range.start.character,
				here: t.here === null || !sameFile(t.uri, this.uri) ? null : [(t.here as TextRange).from, (t.here as TextRange).to],
			})));
		});
	}

	documentSymbols(done: (found: OutlineItem[] | null) => void): int32 {
		return documentSymbols(this.server.requests, this.doc, done);
	}

	codeActions(from: int32, to: int32, done: (found: CodeAction[] | null) => void): int32 {
		return codeActions(this.server.requests, this.doc, from, to, this.diagnostics.within(this.doc, from, to), done);
	}

	applyAction(action: CodeAction, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 {
		return applyAction(this.server.requests, this.doc, action, done);
	}

	inlayHints(from: int32, to: int32, done: (found: Inlay[] | null) => void): int32 {
		return inlayHints(this.server.requests, this.doc, from, to, done);
	}

	// Who applies the edits to this document that the server asks for on its own, or that an
	// answer to another open document's request carries: the newest of those that have not let go.
	applying(handler: Applier): () => void {
		this.appliers.push(handler);
		return (): void => { this.appliers = this.appliers.filter((a: Applier): boolean => a !== handler); };
	}

	prepares(): boolean { return prepares(this.server.requests); }

	prepareRename(offset: int32, done: (range: [int32, int32] | null, error: string | null) => void): int32 {
		return prepareRename(this.server.requests, this.doc, offset, (s: TextRange | null, error: string | null): void => {
			done(s === null ? null : [(s as TextRange).from, (s as TextRange).to], error);
		});
	}

	rename(offset: int32, name: string, done: (edits: Edit[] | null, others: int32, error: string | null) => void): int32 {
		return rename(this.server.requests, this.doc, offset, name, done);
	}

	cancel(id: int32): void { this.server.cancel(id); }
}

when (testBuild) {
	import { Severity } from "../model/assist/diagnostics";
	import { initialized, reply, started } from "./testing";
	import { framed } from "./protocol/rpc";

	function applyEdit(id: int32): string {
		const edit = `{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"newText":"b"}`;
		return framed(`{"jsonrpc":"2.0","id":${id},"method":"workspace/applyEdit","params":{"edit":{"changes":{"file:///a.ms":[${edit}]}}}}`);
	}

	function sessionOn(server: Server, text: string): Session {
		return new Session(server, "msc lsp", new Document(text), "file:///a.ms", "metascript", (): string => "", (s: Session): void => {});
	}

	test "a refusal names the missing server, a server not ready yet, or what the ready server does not do" {
		assert refusalOf(null, "does not find symbols") == "no language server for this file";
		const [waiting, wire] = started();
		waiting.initialize(null, 1, (e: string | null): void => {});
		assert refusalOf(sessionOn(waiting, "a"), "does not find symbols") == "msc lsp is not ready";
		const [server, sent] = initialized("{\"textDocumentSync\":2}");
		const s = sessionOn(server, "a");
		assert refusalOf(s, "does not find symbols") == "msc lsp does not find symbols";
		s.close();
		assert refusalOf(s, "does not find symbols") == "msc lsp is not ready";
	}

	test "problems give the diagnostics back as positions in the text now" {
		const [server, wire] = initialized("{\"textDocumentSync\":2}");
		const d = new Document("ab\ncd\n");
		const s = new Session(server, "msc lsp", d, "file:///a.ms", "metascript", (): string => "", (x: Session): void => {});
		s.seed([{
			line: 1, character: 0, endLine: 1, endCharacter: 2, severity: Severity.Error,
			message: "m", source: "s", unnecessary: false, raw: "{}",
		}]);
		const _e = d.splice({ from: 0, to: 0, text: "x\n" });
		const p = s.problems();
		assert p.length == 1 && p[0].line == 2 && p[0].character == 0 && p[0].endLine == 2 && p[0].endCharacter == 2;
		s.ended();
		assert s.problems().length == 0;
	}

	test "a format of a selection sends its range, and a prepared rename comes back as offsets" {
		const [server, wire] = initialized("{\"textDocumentSync\":2,\"documentRangeFormattingProvider\":true,"
			+ "\"renameProvider\":{\"prepareProvider\":true}}");
		const s = sessionOn(server, "let abc = 1;\n");
		const _f = s.format([4, 7], "\t", (edits: Edit[] | null, error: string | null): void => {});
		assert wire.last().includes("\"range\":{\"start\":{\"line\":0,\"character\":4},\"end\":{\"line\":0,\"character\":7}}");
		let got: [int32, int32] | null = null;
		const id = s.prepareRename(5, (range: [int32, int32] | null, error: string | null): void => { got = range; });
		server.receive(reply(id, "{\"start\":{\"line\":0,\"character\":4},\"end\":{\"line\":0,\"character\":7}}"));
		assert got !== null && (got as [int32, int32])[0] == 4 && (got as [int32, int32])[1] == 7;
		assert s.prepares();
	}

	test "edits the server asks for reach the applier until it lets go" {
		const [server, wire] = initialized("{\"textDocumentSync\":2}");
		const s = sessionOn(server, "a");
		let applied = 0;
		const stop = s.applying((edits: Edit[], others: int32): string | null => {
			applied += 1;
			return null;
		});
		server.receive(applyEdit(7));
		stop();
		server.receive(applyEdit(8));
		assert applied == 1;
	}

	test "of two appliers the newest gets the server's edits, and the one left still does when either lets go" {
		const [server, wire] = initialized("{\"textDocumentSync\":2}");
		const s = sessionOn(server, "a");
		const got: string[] = [];
		const applier = (name: string): (() => void) => s.applying((edits: Edit[], others: int32): string | null => {
			got.push(name);
			return null;
		});
		const stopFirst = applier("first");
		const stopSecond = applier("second");
		server.receive(applyEdit(7));
		stopSecond();
		server.receive(applyEdit(8));
		const stopThird = applier("third");
		stopFirst();
		server.receive(applyEdit(9));
		stopThird();
		server.receive(applyEdit(10));
		assert got.join(",") == "second,first,third" && wire.last().includes("nothing applies edits yet");
	}

	test "a watcher hears each change of the session until it lets go" {
		const [server, wire] = initialized("{\"textDocumentSync\":2}");
		const s = sessionOn(server, "a");
		let heard = 0;
		const stop = s.watch((): void => { heard += 1; });
		s.changed();
		stop();
		s.changed();
		assert heard == 1;
	}

	test "a watcher may add and drop watchers of its session: one dropped before its turn is not called, one added hears the next change" {
		const [server, wire] = initialized("{\"textDocumentSync\":2}");
		const s = sessionOn(server, "a");
		let heard: string[] = [];
		const hears = (name: string): () => void => (): void => { heard.push(name); };
		let dropFirst = (): void => {};
		let dropSecond = (): void => {};
		dropFirst = s.watch((): void => {
			heard.push("first");
			dropFirst();
			dropSecond();
			const _added = s.watch(hears("added"));
		});
		dropSecond = s.watch(hears("second"));
		const _kept = s.watch(hears("kept"));
		s.changed();
		assert heard.join(",") == "first,kept";
		heard = [];
		s.changed();
		assert heard.join(",") == "kept,added";
	}

	test "signature triggers include the retrigger characters, and a closed session asks nothing" {
		const [server, wire] = initialized("{\"textDocumentSync\":2,\"workspaceSymbolProvider\":true,"
			+ "\"signatureHelpProvider\":{\"triggerCharacters\":[\"(\"],\"retriggerCharacters\":[\",\"]}}");
		const s = sessionOn(server, "f(");
		const triggers = s.signatureTriggers();
		assert triggers.length == 2 && triggers[0] == "(" && triggers[1] == ",";
		assert s.ready() && s.workspaceSymbols("f", (found: ProjectSymbol[] | null): void => {}) > 0;
		s.close();
		assert !s.ready() && s.workspaceSymbols("f", (found: ProjectSymbol[] | null): void => {}) == -1;
	}
}
