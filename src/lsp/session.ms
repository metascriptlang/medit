import { Document, Edit, TextRange } from "../model/document";
import { Diagnostic, Diagnostics, Problem } from "../model/diagnostics";
import { Completion } from "../model/completion";
import { SignatureAsk, SignatureHelp } from "../model/signatures";
import { Occurrence } from "../model/occurrences";
import { Place, Seek } from "../model/references";
import { ProjectSymbol } from "../model/projectSymbols";
import { OutlineItem } from "../model/outline";
import { CodeAction } from "../model/actions";
import { Inlay } from "../model/inlays";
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

export class Session {
	readonly name: string;
	readonly uri: string;
	readonly diagnostics: Diagnostics = new Diagnostics();
	private server: Server;
	private doc: Document;
	private open: boolean = true;
	private shown: () => string;
	private forget: (s: Session) => void;
	private watchers: Array<() => void> = [];
	private editing: (edits: Edit[], others: int32) => string | null = (edits: Edit[], others: int32): string | null => "nothing applies edits yet";

	constructor(server: Server, name: string, doc: Document, uri: string, languageId: string, shown: () => string, forget: (s: Session) => void) {
		this.server = server;
		this.name = name;
		this.doc = doc;
		this.uri = uri;
		this.shown = shown;
		this.forget = forget;
		server.open(doc, uri, languageId);
		server.applyEdits(doc, (edits: Edit[], others: int32): string | null => this.editing(edits, others));
	}

	changed(): void {
		for (const w of this.watchers) { w(); }
	}

	watch(handler: () => void): void { this.watchers.push(handler); }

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
	// answer to another open document's request carries.
	applying(handler: (edits: Edit[], others: int32) => string | null): void { this.editing = handler; }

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
