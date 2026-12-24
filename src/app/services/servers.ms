import { Accessor, accessor, createSignal } from "../../../../neon/src/core/signal";
import { Document } from "../../model/core/document";
import { Language, languageOf } from "../../model/core/language";
import { FileProblems } from "../../model/assist/problems";
import { Link, Session } from "../../lsp/session";
import { Connection } from "../../lsp/connection";
import { Away } from "../../lsp/workspaceEdit";
import { Platform } from "../platform";

export struct Opened {
	session: Session | null;
	note: string;
}

export interface Servers {
	open: (key: string, doc: Document, uri: string) => Opened;
	problems: Accessor<FileProblems[]>;
}

// One language server per command, started by the first file that needs it. Edits a server sends
// for files that are not open go to `onEditsElsewhere`.
export function createServers(platform: Platform, onEditsElsewhere: (files: Away[]) => string | null): Servers {
	const connections = new Map<string, Connection>();
	const [heard, setHeard] = createSignal<int32>(0);
	let count = 0;
	const connected = (server: string): Connection | null => {
		const known = connections.get(server);
		if (known !== undefined) { return known as Connection; }
		if (platform.link === null) { return null; }
		const link = (platform.link as (command: string) => Link | null)(server);
		if (link === null) { return null; }
		const connection = new Connection(link as Link, server, platform.rootUri, platform.processId);
		connection.editsElsewhere(onEditsElsewhere);
		connection.watch((): void => {
			count += 1;
			setHeard(count);
		});
		connections.set(server, connection);
		return connection;
	};
	return {
		open: (key: string, doc: Document, uri: string): Opened => {
			const language = languageOf(key);
			if (language === null || platform.link === null) { return { session: null, note: "" }; }
			const { id, server } = language as Language;
			const connection = connected(server);
			if (connection === null) { return { session: null, note: `cannot start ${server}` }; }
			return { session: (connection as Connection).open(doc, uri, id), note: "" };
		},
		problems: accessor((): FileProblems[] => {
			heard();
			let out: FileProblems[] = [];
			for (const [_server, connection] of connections) { out = out.concat(connection.files()); }
			return out;
		}),
	};
}

when (testBuild) {
	import { createRoot } from "../../../../neon/src/core/owner";
	import { createMemo } from "../../../../neon/src/core/memo";
	import { flush } from "../../../../neon/src/core/runtime";
	import { framed } from "../../lsp/protocol/rpc";
	import { Clip } from "../../commands/index";
	import { sampleDisk } from "../files/sampleDisk";

	class Pipe {
		started: string[] = [];
		ready: () => void = (): void => {};
		inbox: string = "";

		link(command: string): Link | null {
			if (command.startsWith("rust")) { return null; }
			this.started.push(command);
			return {
				send: (bytes: string): boolean => true,
				take: (): string => {
					const bytes = this.inbox;
					this.inbox = "";
					return bytes;
				},
				ended: (): boolean => false,
				stop: (): void => {},
				listen: (ready: () => void): void => { this.ready = ready; },
			};
		}
	}

	const NO_CLIP: Clip = { write: (text: string): void => {}, read: (done: (text: string) => void): void => {} };

	function platformOver(pipe: Pipe | null): Platform {
		return {
			disk: sampleDisk(),
			clip: NO_CLIP,
			fail: (message: string): void => {},
			link: pipe === null ? null : (command: string): Link | null => (pipe as Pipe).link(command),
			rootUri: null,
			processId: null,
		};
	}

	test "a server starts once for the files of its language, and none starts without a link or a language" {
		const pipe = new Pipe();
		const servers = createServers(platformOver(pipe), (files: Away[]): string | null => null);
		const a = servers.open("a.ms", new Document("a"), "file:///a.ms");
		const b = servers.open("b.ms", new Document("b"), "file:///b.ms");
		assert a.session !== null && b.session !== null && pipe.started.join("|") == "msc lsp";
		assert servers.open("notes.txt", new Document(""), "file:///notes.txt").session === null;
		const refused = servers.open("main.rs", new Document(""), "file:///main.rs");
		assert refused.session === null && refused.note == "cannot start rust-analyzer";
		const none = createServers(platformOver(null), (files: Away[]): string | null => null).open("a.ms", new Document("a"), "file:///a.ms");
		assert none.session === null && none.note == "";
	}

	test "a computation reading the problems runs again when a server publishes some" {
		const pipe = new Pipe();
		const servers = createServers(platformOver(pipe), (files: Away[]): string | null => null);
		const _a = servers.open("a.ms", new Document("abc"), "file:///a.ms");
		const count = createRoot<Accessor<int32>>((d: () => void): Accessor<int32> =>
			createMemo<int32>((): int32 => {
				let n = 0;
				for (const f of servers.problems()) { n += f.problems.length as int32; }
				return n;
			}));
		assert count() == 0;
		pipe.inbox = framed("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":\"file:///a.ms\",\"diagnostics\":[{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":1}},\"severity\":1,\"message\":\"bad\"}]}}");
		pipe.ready();
		flush();
		assert count() == 1 && servers.problems()[0].problems[0].message == "bad";
	}
}
