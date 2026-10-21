import { Bias, Document, Edit } from "../model/core/document";
import { Client, NotificationHandler, Reply, failed } from "./protocol/client";
import { CLIENT_CAPABILITIES } from "./protocol/capabilities";
import { quoted } from "./protocol/json";
import { Position } from "./protocol/position";
import { sameFile } from "./protocol/uri";
import { DocumentSync, SyncKind } from "./sync";
import { Answered, EditsDone, Opened, Refused, Requests, Seen } from "./requests";
import { Away, notOpen, workspaceEdit } from "./workspaceEdit";

export enum State {
	Starting,
	Ready,
	Stopped,
}

export class Server {
	private client: Client;
	private state: State = State.Starting;
	private queued: Array<[string, string]> = [];
	private opened: Opened[] = [];
	private syncKind: SyncKind = SyncKind.Full;
	private saveText: boolean = false;
	private capabilities: JsonValue = jsonNull();
	private elsewhere: (files: Away[]) => string | null = notOpen;
	readonly requests: Requests;

	constructor(write: (bytes: string) => void, complain: (message: string) => void) {
		this.client = new Client(write, complain);
		this.requests = {
			ready: (): boolean => this.ready(),
			isOpen: (doc: Document): boolean => this.find(doc) !== null,
			provides: (capability: string): boolean => this.provides(capability),
			option: (provider: string, field: string): boolean =>
				this.capabilities.getDynamicField(provider).getDynamicField(field).asBoolean(false),
			triggers: (provider: string, field: string): string[] => this.triggers(provider, field),
			uriOf: (doc: Document): string => this.uriOf(doc),
			request: (doc: Document, method: string, params: string, done: Answered, refused: Refused): int32 =>
				this.request(doc, method, params, done, refused),
			requestWorkspace: (method: string, params: string, done: (result: JsonValue) => void, refused: Refused): int32 =>
				this.requestWorkspace(method, params, done, refused),
			keeps: (doc: Document, version: int32): boolean => {
				const o = this.find(doc);
				return o !== null && (o as Opened).sync.keeps(version);
			},
			offsetAt: (doc: Document, version: int32 | null, p: Position, bias: Bias): int32 | null => {
				const o = this.find(doc);
				return o === null ? null : (o as Opened).sync.offsetAt(doc, version, p, bias);
			},
			versions: (doc: Document | null): Seen => this.versions(doc),
			held: (seen: Seen, uri: string): int32 => this.held(seen, uri),
			workspaceEdit: (asked: Document | null, seen: Seen, edit: JsonValue, done: EditsDone): void => {
				workspaceEdit(this.requests, this.elsewhere, asked, seen, edit, done);
			},
		};
		this.client.answer("workspace/applyEdit", (params: JsonValue): string => {
			let failure: string | null = null;
			this.requests.workspaceEdit(null, this.versions(null), params.getDynamicField("edit"), (edits: Edit[] | null, others: int32, error: string | null): void => {
				failure = error;
			});
			return failure === null ? "{\"applied\":true}" : `{"applied":false,"failureReason":${quoted(failure as string)}}`;
		});
		this.client.answer("workspace/configuration", (params: JsonValue): string => {
			const items = params.getDynamicField("items");
			const nulls: string[] = [];
			for (let i = 0; i < items.length(); i++) { nulls.push("null"); }
			return `[${nulls.join(",")}]`;
		});
		this.client.answer("client/registerCapability", (params: JsonValue): string => "null");
		this.client.answer("client/unregisterCapability", (params: JsonValue): string => "null");
		this.client.answer("window/workDoneProgress/create", (params: JsonValue): string => "null");
	}

	ready(): boolean { return this.state == State.Ready; }
	stopped(): boolean { return this.state == State.Stopped; }
	pending(): int32 { return this.client.pending(); }

	provides(capability: string): boolean {
		const v = this.capabilities.getDynamicField(capability);
		return v.kind != JsonKind.Null && !(v.kind == JsonKind.Bool && !v.asBoolean());
	}

	triggers(provider: string, field: string): string[] {
		const list = this.capabilities.getDynamicField(provider).getDynamicField(field);
		const out: string[] = [];
		for (let i = 0; i < list.length(); i++) { out.push(list.at(i).asString()); }
		return out;
	}

	receive(chunk: string): void { this.client.receive(chunk); }

	on(method: string, handler: NotificationHandler): void { this.client.on(method, handler); }

	initialize(rootUri: string | null, processId: int32 | null, done: (error: string | null) => void): void {
		const root = rootUri === null ? "null" : JSON.stringify<string>(rootUri as string);
		const pid = processId === null ? "null" : `${processId as int32}`;
		const params = `{"processId":${pid},"rootUri":${root},"capabilities":${CLIENT_CAPABILITIES},`
			+ `"clientInfo":{"name":"medic"}}`;
		const _id = this.client.request("initialize", params, (r: Reply): void => {
			if (r.failed()) {
				this.state = State.Stopped;
				done(`initialize failed: ${r.message}`);
				return;
			}
			this.capabilities = r.result.getDynamicField("capabilities");
			this.readSync();
			this.state = State.Ready;
			this.client.notify("initialized", "{}");
			for (const [method, params] of this.queued) { this.client.notify(method, params); }
			this.queued = [];
			done(null);
		});
	}

	private readSync(): void {
		const sync = this.capabilities.getDynamicField("textDocumentSync");
		if (sync.kind == JsonKind.Int || sync.kind == JsonKind.Number) {
			this.syncKind = sync.asInt32() as SyncKind;
			return;
		}
		this.syncKind = sync.getDynamicField("change").asInt32(SyncKind.None as int32) as SyncKind;
		const save = sync.getDynamicField("save");
		this.saveText = save.getDynamicField("includeText").asBoolean(false);
	}

	private send(method: string, params: string): void {
		if (this.state == State.Ready) {
			this.client.notify(method, params);
		} else if (this.state == State.Starting) {
			this.queued.push([method, params]);
		}
	}

	open(doc: Document, uri: string, languageId: string): void {
		const sync = new DocumentSync(uri, languageId, doc);
		this.opened.push(new Opened(doc, sync));
		this.send("textDocument/didOpen", sync.opened(doc));
	}

	close(doc: Document): void {
		const o = this.find(doc);
		if (o === null) { return; }
		this.opened = this.opened.filter((x: Opened): boolean => x !== o);
		this.send("textDocument/didClose", (o as Opened).sync.closed());
	}

	private find(doc: Document): Opened | null {
		for (const o of this.opened) {
			if (o.doc === doc) { return o; }
		}
		return null;
	}

	private uriOf(doc: Document): string {
		const o = this.find(doc);
		return o === null ? "" : (o as Opened).sync.uri;
	}

	private versions(doc: Document | null): Seen {
		if (doc !== null) { this.changed(doc as Document); }
		return this.opened.map((o: Opened): [Opened, int32] => [o, o.sync.lspVersion()]);
	}

	private held(seen: Seen, uri: string): int32 {
		for (let i = 0; i < (seen.length as int32); i++) {
			const o = seen[i][0];
			if (sameFile(uri, o.sync.uri) && this.find(o.doc) === o) { return i; }
		}
		return -1;
	}

	changed(doc: Document): void {
		const o = this.find(doc);
		if (o === null) { return; }
		const params = (o as Opened).sync.changed(doc, this.state == State.Ready ? this.syncKind : SyncKind.Full);
		if (params !== null) { this.send("textDocument/didChange", params as string); }
	}

	saved(doc: Document): void {
		const o = this.find(doc);
		if (o === null) { return; }
		this.changed(doc);
		this.send("textDocument/didSave", (o as Opened).sync.saved(doc, this.saveText));
	}

	shutdown(done: () => void): void {
		if (this.state != State.Ready) {
			this.state = State.Stopped;
			done();
			return;
		}
		for (const o of this.opened) { this.client.notify("textDocument/didClose", o.sync.closed()); }
		const _id = this.client.request("shutdown", "null", (r: Reply): void => {
			this.client.notify("exit", "null");
			this.state = State.Stopped;
			done();
		});
	}

	ended(): void { this.state = State.Stopped; }

	private request(doc: Document, method: string, params: string, done: Answered, refused: Refused): int32 {
		const o = this.find(doc);
		if (this.state != State.Ready || o === null) { return -1; }
		this.changed(doc);
		const version = (o as Opened).sync.lspVersion();
		return this.client.request(method, params, (r: Reply): void => {
			if (r.failed()) { refused(r.message); }
			else { done(r.result, version); }
		});
	}

	private requestWorkspace(method: string, params: string, done: (result: JsonValue) => void, refused: Refused): int32 {
		if (this.state != State.Ready) { return -1; }
		for (const o of this.opened) { this.changed(o.doc); }
		return this.client.request(method, params, (r: Reply): void => {
			if (r.failed()) { refused(r.message); }
			else { done(r.result); }
		});
	}

	cancel(id: int32): void { if (id > 0) { this.client.cancel(id); } }

	// Who applies the edits a workspace edit makes to this open document, other than the one a
	// request asked about: `apply` gets them and how many files that are not open the edit
	// changes, and gives back why it did not apply them, or null.
	editsElsewhere(apply: (files: Away[]) => string | null): void { this.elsewhere = apply; }

	applyEdits(doc: Document, apply: (edits: Edit[], others: int32) => string | null): void {
		const o = this.find(doc);
		if (o !== null) { (o as Opened).apply = apply; }
	}
}

when (testBuild) {
	import { framed } from "./protocol/rpc";

	test "notifications wait for initialize, then follow initialized in order" {
		const sent: string[] = [];
		const server = new Server((bytes: string): void => { sent.push(bytes); }, (m: string): void => {});
		const d = new Document("abc");
		let failure: string | null = "pending";
		server.initialize("file:///w", 7, (e: string | null): void => { failure = e; });
		server.open(d, "file:///w/a.ms", "metascript");
		const _e = d.splice({ from: 3, to: 3, text: "d" });
		server.changed(d);
		assert sent.length == 1 && sent[0].includes("\"method\":\"initialize\"");
		server.receive(framed("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"capabilities\":{\"textDocumentSync\":{\"openClose\":true,\"change\":2,\"save\":{\"includeText\":true}},\"hoverProvider\":true}}}"));
		assert failure === null && server.ready();
		assert sent.length == 4;
		assert sent[1].includes("\"method\":\"initialized\"");
		assert sent[2].includes("textDocument/didOpen") && sent[2].includes("\"text\":\"abc\"");
		assert sent[3].includes("textDocument/didChange") && sent[3].includes("\"text\":\"abcd\"");
		const _f = d.splice({ from: 0, to: 1, text: "" });
		server.changed(d);
		assert sent[4].includes("\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":1}}");
		server.saved(d);
		assert sent[5].includes("textDocument/didSave") && sent[5].includes("\"text\":\"bcd\"");
		assert server.provides("hoverProvider") && !server.provides("definitionProvider");
	}
}
