import { Document } from "../core/document";
import { EditorConfigFile } from "../editing/editorconfig";
import { Query } from "../navigation/find";
import { ProjectResults } from "./projectSearch";

export struct FileText {
	text: string;
	uri: string;
	error: string | null;
}

// The project's files as the editor reaches them: a key names a file, `shown` is how a person
// reads it, and a stamp changes each time the file changes on disk ("" when there is none).
export interface Disk {
	read: (key: string) => FileText;
	store: (key: string, text: string) => string | null;
	stamps: (keys: string[]) => string[];
	files: () => string[];
	search: (q: Query, openDoc: (key: string) => Document | null) => ProjectResults;
	editorConfigs: (key: string) => EditorConfigFile[];
	keyOf: (shown: string) => string;
	keyOfUri: (uri: string) => string | null;
	shown: (key: string) => string;
	inProject: (uri: string) => boolean;
}

// How a person reads a file a server names by uri: its shown path when it is a project file.
export function shownUri(disk: Disk, uri: string): string {
	const key = disk.keyOfUri(uri);
	return key === null ? uri : disk.shown(key as string);
}
