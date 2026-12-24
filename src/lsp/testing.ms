import { Document } from "../model/core/document";
import { framed } from "./protocol/rpc";
import { Server } from "./server";

export class Wire {
	sent: string[] = [];

	last(): string { return this.sent[this.sent.length - 1]; }
}

export const SERVES_ALL = "{\"textDocumentSync\":2,\"completionProvider\":{\"triggerCharacters\":[\".\"],\"resolveProvider\":true},"
	+ "\"signatureHelpProvider\":{\"triggerCharacters\":[\"(\",\",\"]},\"documentFormattingProvider\":true,\"documentHighlightProvider\":true,"
	+ "\"renameProvider\":{\"prepareProvider\":true},\"referencesProvider\":true,\"documentSymbolProvider\":true,"
	+ "\"codeActionProvider\":{\"resolveProvider\":true},\"executeCommandProvider\":{\"commands\":[\"fix.all\"]},\"inlayHintProvider\":true,"
	+ "\"hoverProvider\":true}";

export function started(): [Server, Wire] {
	const wire = new Wire();
	const server = new Server((bytes: string): void => { wire.sent.push(bytes); }, (m: string): void => {});
	return [server, wire];
}

export function reply(id: int32, result: string): string {
	return framed(`{"jsonrpc":"2.0","id":${id},"result":${result}}`);
}

export function failure(id: int32, message: string): string {
	return framed(`{"jsonrpc":"2.0","id":${id},"error":{"code":-32603,"message":"${message}"}}`);
}

export function initialized(capabilities: string): [Server, Wire] {
	const [server, wire] = started();
	server.initialize(null, 1, (e: string | null): void => {});
	server.receive(reply(1, `{"capabilities":${capabilities}}`));
	return [server, wire];
}

export function serving(text: string): [Server, Wire, Document] {
	const [server, wire] = initialized(SERVES_ALL);
	const d = new Document(text);
	server.open(d, "file:///a.ms", "metascript");
	return [server, wire, d];
}
