import { Document } from "../../model/core/document";
import { EditorConfigFile } from "../../model/editing/editorconfig";
import { Query } from "../../model/navigation/find";
import { Disk, FileText } from "../../model/workspace/disk";
import { ProjectResults, searchProject } from "../../model/workspace/projectSearch";
import { SAMPLE } from "../sample";

export const SAMPLE_PATH = "sample.ms";
export const SAMPLE_URI = "file:///medic/sample.ms";

export function sampleDisk(): Disk {
	return {
		read: (key: string): FileText => key == SAMPLE_PATH ? { text: SAMPLE, uri: SAMPLE_URI, error: null }
			: { text: "", uri: "", error: `the web build has no file ${key}: start the bridge with --root` },
		store: (key: string, text: string): string | null => `the web build has no file to save ${text.byteLength} bytes to`,
		stamps: (keys: string[]): string[] => keys.map((key: string): string => ""),
		files: (): string[] => [],
		search: (q: Query, openDoc: (key: string) => Document | null): ProjectResults => searchProject(
			[SAMPLE_PATH],
			openDoc,
			(key: string): string | null => key == SAMPLE_PATH ? SAMPLE : null,
			q,
		),
		editorConfigs: (key: string): EditorConfigFile[] => [],
		keyOf: (shown: string): string => shown,
		keyOfUri: (uri: string): string | null => uri == SAMPLE_URI ? SAMPLE_PATH : null,
		shown: (key: string): string => key,
		inProject: (uri: string): boolean => uri == SAMPLE_URI,
	};
}

when (testBuild) {
	test "the sample disk holds only the sample, finds text in it and saves nothing" {
		const disk = sampleDisk();
		assert disk.read(SAMPLE_PATH).text == SAMPLE && disk.read("other.ms").error !== null;
		assert disk.store(SAMPLE_PATH, "ab") == "the web build has no file to save 2 bytes to";
		assert disk.keyOfUri(SAMPLE_URI) == SAMPLE_PATH && disk.inProject(SAMPLE_URI) && !disk.inProject("file:///x.ms");
		const found = disk.search({ text: "function", caseSensitive: true, wholeWord: false }, (key: string): Document | null => null);
		assert found.files.length == 1 && found.files[0].key == SAMPLE_PATH;
	}
}
