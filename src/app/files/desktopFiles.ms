import { cwd } from "std/process";
import { changeStamp, exists, readFile, rename, writeFile } from "std/fs";
import { dirname, join, normalize, resolve } from "std/fs/path";
import { Document } from "../../model/core/document";
import { EditorConfigFile } from "../../model/editing/editorconfig";
import { Query } from "../../model/navigation/find";
import { Disk, FileText } from "../../model/workspace/disk";
import { ProjectResults, searchProject } from "../../model/workspace/projectSearch";
import { filePath, fileUri } from "../../lsp/protocol/uri";
import { projectFiles } from "./projectFiles";

const ROOT_MARKER = ".git";
export const SAVE_SUFFIX = ".medic-save";

export function store(path: string, text: string): string | null {
	const temp = `${path}${SAVE_SUFFIX}`;
	const wrote = writeFile(temp, text);
	if (!wrote.ok) { return `cannot save: ${wrote.error.toString()}`; }
	const moved = rename(temp, path);
	if (!moved.ok) { return `saved to ${temp}, but cannot replace the file: ${moved.error.toString()}`; }
	return null;
}

export function canonical(path: string): string {
	const full = normalize(resolve(path, cwd()));
	return full.byteLength >= 2 && full.byteAt(1) == ":".code ? full.byteSlice(0, 1).toUpperCase() + full.byteSlice(1, full.byteLength) : full;
}

export function projectRoot(file: string): string {
	let dir = dirname(file);
	while (!exists(join(dir, ROOT_MARKER))) {
		const up = dirname(dir);
		if (up == dir) { return dirname(file); }
		dir = up;
	}
	return dir;
}

export function editorConfigs(path: string): EditorConfigFile[] {
	const found: EditorConfigFile[] = [];
	let dir = dirname(path);
	while (true) {
		const text = readFile(join(dir, ".editorconfig"));
		if (text.ok) { found.push({ dir, text: text.value }); }
		const up = dirname(dir);
		if (up == dir) {
			found.reverse();
			return found;
		}
		dir = up;
	}
}

function readText(key: string): string | null {
	const text = readFile(key);
	return text.ok ? text.value : null;
}

export function desktopDisk(root: string): Disk {
	const under = root.endsWith("/") ? root : `${root}/`;
	const keyOfUri = (uri: string): string | null => {
		const path = filePath(uri);
		return path === null ? null : canonical(path as string);
	};
	return {
		read: (key: string): FileText => {
			const text = readFile(key);
			return text.ok ? { text: text.value, uri: fileUri(key), error: null }
				: { text: "", uri: "", error: `cannot read ${key}: ${text.error.toString()}` };
		},
		store,
		stamps: (keys: string[]): string[] => keys.map((key: string): string => changeStamp(key)),
		files: (): string[] => projectFiles(root),
		search: (q: Query, openDoc: (key: string) => Document | null): ProjectResults => searchProject(
			projectFiles(root).map((shown: string): string => canonical(join(root, shown))),
			openDoc,
			readText,
			q,
		),
		editorConfigs,
		keyOf: (shown: string): string => canonical(join(root, shown)),
		keyOfUri,
		shown: (key: string): string => key.startsWith(under) ? key.byteSlice(under.byteLength, key.byteLength) : key,
		inProject: (uri: string): boolean => {
			const key = keyOfUri(uri);
			return key !== null && (key as string).startsWith(under);
		},
	};
}

when (testBuild) {
	import { env } from "std/process";
	import { mkdir, removeAll } from "std/fs";

	function scratch(name: string): string {
		const temp = env.get("TEMP");
		const base = canonical(temp.byteLength > 0 ? temp : "/tmp");
		const dir = join(base, `medic-${name}`);
		const _cleared = removeAll(dir);
		const _made = mkdir(dir);
		return dir;
	}

	function made(path: string): void {
		const _d = mkdir(path);
	}

	function written(path: string, text: string): void {
		const _w = writeFile(path, text);
	}

	test "a save replaces the file whole and leaves no temporary file behind" {
		const dir = scratch("store");
		const path = join(dir, "a.ms");
		written(path, "old");
		assert store(path, "new") === null;
		assert (readText(path) as string) == "new" && !exists(`${path}${SAVE_SUFFIX}`);
	}

	test "a save into a folder that is gone fails with the reason and writes nothing" {
		const dir = scratch("storeFail");
		const path = join(join(dir, "missing"), "a.ms");
		const failed = store(path, "x");
		assert failed !== null && (failed as string).startsWith("cannot save: ") && !exists(path);
	}

	test "a path is made absolute against the working directory, with its drive letter upper case" {
		const here = canonical(".");
		assert canonical("src/../src/app") == join(here, "src/app");
		if (here.byteAt(1) == ":".code) { assert canonical("c:/x/../y") == "C:/y"; }
	}

	test "a file's project is the nearest folder above it holding .git, else its own folder" {
		const dir = scratch("root");
		made(join(dir, "proj"));
		made(join(dir, "proj/.git"));
		made(join(dir, "proj/src"));
		made(join(dir, "loose"));
		assert projectRoot(join(dir, "proj/src/a.ms")) == join(dir, "proj");
		assert projectRoot(join(dir, "loose/a.ms")) == join(dir, "loose");
	}

	test "editorconfig files are read from the drive down to the file's folder" {
		const dir = scratch("configs");
		made(join(dir, "a"));
		made(join(dir, "a/b"));
		written(join(dir, ".editorconfig"), "outer");
		written(join(dir, "a/b/.editorconfig"), "inner");
		const found = editorConfigs(join(dir, "a/b/x.ms"));
		const mine = found.filter((f: EditorConfigFile): boolean => f.dir.startsWith(dir));
		assert mine.length == 2 && mine[0].text == "outer" && mine[1].text == "inner" && mine[1].dir == join(dir, "a/b");
		assert found[found.length - 1].dir == join(dir, "a/b");
	}

	test "a disk shows keys under its root by their path inside it, and knows which uris are in the project" {
		const dir = scratch("disk");
		written(join(dir, "a.ms"), "alpha");
		const disk = desktopDisk(dir);
		const key = disk.keyOf("a.ms");
		assert key == join(dir, "a.ms") && disk.shown(key) == "a.ms" && disk.shown("/elsewhere/b.ms") == "/elsewhere/b.ms";
		assert disk.read(key).text == "alpha" && disk.read(join(dir, "nope")).error !== null;
		assert disk.inProject(fileUri(key)) && !disk.inProject(fileUri(join(dirname(dir), "other.ms")));
		assert disk.keyOfUri(fileUri(key)) == key && disk.keyOfUri("untitled:1") === null;
		assert disk.stamps([key])[0].byteLength > 0 && disk.stamps([join(dir, "nope")])[0] == "";
	}
}
