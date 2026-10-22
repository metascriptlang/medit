import { Document } from "../../model/core/document";
import { EditorConfigFile } from "../../model/editing/editorconfig";
import { Query } from "../../model/navigation/find";
import { Disk, FileText } from "../../model/workspace/disk";
import { ProjectResults, withOpenFiles } from "../../model/workspace/projectSearch";
import { filePath } from "../../lsp/protocol/uri";

export struct Reply {
	status: int32;
	text: string;
}

export interface Bridge {
	file: (method: string, path: string, body: string) => Reply;
	files: () => Reply;
	search: (q: Query) => Reply;
	stamps: (keys: string[]) => Reply;
}

export struct Listing {
	rootUri: string;
	files: string[];
}

struct Stamps {
	stamps: string[];
}

const NOTHING_FOUND: ProjectResults = { files: [], matches: 0, limitReached: false };

export function listingOf(reply: Reply): Result<Listing, string> {
	if (reply.status != 200) { return Result.err(`listing the project through the bridge: ${reply.status} ${reply.text}`); }
	const parsed = JSON.parseValue(reply.text);
	if (!parsed.ok) { return Result.err(`the bridge sent the project's files as no JSON: ${parsed.error}`); }
	const listed = parsed.value.getDynamicField("files");
	const files: string[] = [];
	for (let i = 0; i < (listed.length() as int32); i++) { files.push(listed.at(i).asString()); }
	return Result.ok({ rootUri: parsed.value.getDynamicField("rootUri").asString(), files });
}

export function fileTextOf(key: string, reply: Reply): FileText {
	if (reply.status != 200) { return { text: "", uri: "", error: `opening ${key} through the bridge: ${reply.status} ${reply.text}` }; }
	const parsed = JSON.parseValue(reply.text);
	if (!parsed.ok) { return { text: "", uri: "", error: `the bridge sent ${key} as no JSON: ${parsed.error}` }; }
	return { text: parsed.value.getDynamicField("text").asString(), uri: parsed.value.getDynamicField("uri").asString(), error: null };
}

export function resultsOf(reply: Reply): Result<ProjectResults, string> {
	if (reply.status != 200) { return Result.err(`searching through the bridge: ${reply.status} ${reply.text}`); }
	const parsed = JSON.parse<ProjectResults>(reply.text);
	if (!parsed.ok) { return Result.err(`the bridge sent search results as no JSON: ${parsed.error}`); }
	return Result.ok(parsed.value);
}

export function stampsOf(keys: string[], reply: Reply): Result<string[], string> {
	if (reply.status != 200) { return Result.err(`stamping files through the bridge: ${reply.status} ${reply.text}`); }
	const parsed = JSON.parse<Stamps>(reply.text);
	if (!parsed.ok || parsed.value.stamps.length != keys.length) {
		return Result.err(`the bridge sent stamps that do not match ${keys.length} files: ${reply.text}`);
	}
	return Result.ok(parsed.value.stamps);
}

export function under(path: string, dir: string): string | null {
	const at = dir.byteLength;
	if (path.byteLength <= at || path.byteAt(at) != "/".code) { return null; }
	if (path.byteSlice(0, 1).toLowerCase() != dir.byteSlice(0, 1).toLowerCase() || path.byteSlice(1, at) != dir.byteSlice(1, at)) { return null; }
	return path.byteSlice(at + 1, path.byteLength);
}

export function configDirs(key: string): string[] {
	const dirs: string[] = [""];
	let at = key.byteIndexOf("/", 0);
	while (at >= 0) {
		dirs.push(key.byteSlice(0, at));
		at = key.byteIndexOf("/", at + 1);
	}
	return dirs;
}

export function bridgeDisk(bridge: Bridge, rootUri: string, warn: (message: string) => void): Disk {
	const rootPath = filePath(rootUri) as string;
	const dir = rootPath.endsWith("/") ? rootPath.byteSlice(0, rootPath.byteLength - 1) : rootPath;
	const files = (): string[] => {
		const listing = listingOf(bridge.files());
		if (!listing.ok) {
			warn(listing.error);
			return [];
		}
		return listing.value.files;
	};
	const keyOfUri = (uri: string): string | null => {
		const path = filePath(uri);
		return path === null ? null : under(path as string, dir);
	};
	return {
		read: (key: string): FileText => fileTextOf(key, bridge.file("GET", key, "")),
		store: (key: string, text: string): string | null => {
			const reply = bridge.file("PUT", key, text);
			return reply.status == 204 ? null : `saving ${key} through the bridge: ${reply.status} ${reply.text}`;
		},
		stamps: (keys: string[]): string[] => {
			const stamps = stampsOf(keys, bridge.stamps(keys));
			if (stamps.ok) { return stamps.value; }
			warn(stamps.error);
			return keys.map((key: string): string => "");
		},
		files,
		search: (q: Query, openDoc: (key: string) => Document | null): ProjectResults => {
			const listed = files();
			const found = resultsOf(bridge.search(q));
			if (!found.ok) { warn(found.error); }
			return withOpenFiles(found.ok ? found.value : NOTHING_FOUND, listed, openDoc, q);
		},
		editorConfigs: (key: string): EditorConfigFile[] => {
			const found: EditorConfigFile[] = [];
			for (const d of configDirs(key)) {
				const text = fileTextOf("", bridge.file("GET", d == "" ? ".editorconfig" : `${d}/.editorconfig`, ""));
				if (text.error === null) { found.push({ dir: d, text: text.text }); }
			}
			return found;
		},
		keyOf: (shown: string): string => shown,
		keyOfUri,
		shown: (key: string): string => key,
		inProject: (uri: string): boolean => keyOfUri(uri) !== null,
	};
}

when (testBuild) {
	class FakeBridge {
		texts: Map<string, string> = new Map<string, string>();
		asked: string[] = [];
		listing: Reply = { status: 200, text: "{\"rootUri\":\"file:///c:/work/p\",\"files\":[\"a.ms\",\"src/b.ms\"]}" };
		found: Reply = { status: 200, text: "{\"files\":[],\"matches\":0,\"limitReached\":false}" };
		stamped: Reply = { status: 200, text: "{\"stamps\":[\"7\"]}" };

		bridge(): Bridge {
			return {
				file: (method: string, path: string, body: string): Reply => {
					this.asked.push(`${method} ${path}`);
					if (method == "PUT") { return path == "locked.ms" ? { status: 403, text: "outside" } : { status: 204, text: "" }; }
					const text = this.texts.get(path);
					return text === undefined ? { status: 404, text: "no file" }
						: { status: 200, text: JSON.stringify({ text: text as string, uri: `file:///c:/work/p/${path}` }) };
				},
				files: (): Reply => this.listing,
				search: (q: Query): Reply => this.found,
				stamps: (keys: string[]): Reply => this.stamped,
			};
		}
	}

	test "a path inside the root is named from the root, whatever the case of its drive letter" {
		assert under("c:/work/p/src/a.ms", "C:/work/p") == "src/a.ms";
		assert under("C:/work/p", "C:/work/p") === null && under("C:/work/pq/a.ms", "C:/work/p") === null;
		assert under("C:/Work/p/a.ms", "C:/work/p") === null;
	}

	test "a file's editorconfig folders run from the root down to its own" {
		assert configDirs("a.ms").join("|") == "";
		assert configDirs("src/app/a.ms").join("|") == "|src|src/app";
	}

	test "the bridge's listing, file, stamps and search replies are read, and a refusal names its status" {
		const listing = listingOf({ status: 200, text: "{\"rootUri\":\"file:///r\",\"files\":[\"x\"]}" });
		assert listing.ok;
		if (listing.ok) { assert listing.value.rootUri == "file:///r" && listing.value.files.join(",") == "x"; }
		const refused = listingOf({ status: 403, text: "nope" });
		assert !refused.ok;
		if (!refused.ok) { assert refused.error == "listing the project through the bridge: 403 nope"; }
		const garbled = listingOf({ status: 200, text: "{" });
		assert !garbled.ok;
		assert fileTextOf("a.ms", { status: 404, text: "gone" }).error == "opening a.ms through the bridge: 404 gone";
		const short = stampsOf(["a", "b"], { status: 200, text: "{\"stamps\":[\"1\"]}" });
		assert !short.ok;
		const results = resultsOf({ status: 200, text: "{\"files\":[{\"key\":\"a.ms\",\"hits\":[]}],\"matches\":0,\"limitReached\":true}" });
		assert results.ok;
		if (results.ok) { assert results.value.limitReached && results.value.files[0].key == "a.ms"; }
	}

	test "a bridge disk reads, saves and stamps through the bridge, and tells why when it cannot" {
		const fake = new FakeBridge();
		fake.texts.set("a.ms", "alpha");
		const warned: string[] = [];
		const disk = bridgeDisk(fake.bridge(), "file:///c:/work/p/", (m: string): void => { warned.push(m); });
		const a = disk.read("a.ms");
		assert a.text == "alpha" && a.uri == "file:///c:/work/p/a.ms" && a.error === null;
		assert disk.store("a.ms", "x") === null && disk.store("locked.ms", "x") == "saving locked.ms through the bridge: 403 outside";
		assert disk.stamps(["a.ms"]).join(",") == "7" && disk.files().join(",") == "a.ms,src/b.ms";
		fake.stamped = { status: 500, text: "down" };
		assert disk.stamps(["a.ms"]).join(",") == "" && warned.join("|") == "stamping files through the bridge: 500 down";
	}

	test "a bridge disk takes a file's editorconfigs from the root down, skipping the folders that have none" {
		const fake = new FakeBridge();
		fake.texts.set(".editorconfig", "root=true");
		fake.texts.set("src/app/.editorconfig", "[*]");
		const disk = bridgeDisk(fake.bridge(), "file:///c:/work/p", (m: string): void => {});
		const found = disk.editorConfigs("src/app/a.ms");
		assert found.length == 2 && found[0].dir == "" && found[1].dir == "src/app" && found[1].text == "[*]";
		assert fake.asked.join("|") == "GET .editorconfig|GET src/.editorconfig|GET src/app/.editorconfig";
	}

	test "a bridge disk counts a uri under its root as the project's, and others as outside it" {
		const disk = bridgeDisk(new FakeBridge().bridge(), "file:///c:/work/p", (m: string): void => {});
		assert disk.keyOfUri("file:///C:/work/p/src/b.ms") == "src/b.ms" && disk.inProject("file:///c:/work/p/a.ms");
		assert !disk.inProject("file:///c:/other/a.ms") && disk.keyOfUri("file:///c:/other/a.ms") === null;
		assert disk.shown("src/b.ms") == "src/b.ms" && disk.keyOf("src/b.ms") == "src/b.ms";
	}
}
