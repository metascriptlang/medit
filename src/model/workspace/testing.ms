import { Document } from "../core/document";
import { EditorConfigFile } from "../editing/editorconfig";
import { Query } from "../navigation/find";
import { Disk, FileText } from "./disk";
import { ProjectResults } from "./projectSearch";

export class MemoryDisk {
	texts: Map<string, string> = new Map<string, string>();
	stampOf: Map<string, string> = new Map<string, string>();
	configs: EditorConfigFile[] = [];
	refusesStore: string | null = null;
	stored: string[] = [];

	put(key: string, text: string, stamp: string): void {
		this.texts.set(key, text);
		this.stampOf.set(key, stamp);
	}

	drop(key: string): void {
		this.texts.delete(key);
		this.stampOf.delete(key);
	}

	disk(): Disk {
		return {
			read: (key: string): FileText => {
				const text = this.texts.get(key);
				return text === undefined ? { text: "", uri: "", error: `cannot read ${key}` }
					: { text: text as string, uri: `file:///p/${key}`, error: null };
			},
			store: (key: string, text: string): string | null => {
				if (this.refusesStore !== null) { return this.refusesStore; }
				this.stored.push(`${key}=${text}`);
				this.texts.set(key, text);
				this.stampOf.set(key, `${this.stampOf.get(key) ?? ""}+`);
				return null;
			},
			stamps: (keys: string[]): string[] => keys.map((k: string): string => this.stampOf.get(k) ?? ""),
			files: (): string[] => {
				const out: string[] = [];
				for (const [key, _text] of this.texts) { out.push(key); }
				return out;
			},
			search: (q: Query, openDoc: (key: string) => Document | null): ProjectResults => ({ files: [], matches: 0, limitReached: false }),
			editorConfigs: (key: string): EditorConfigFile[] => this.configs,
			keyOf: (shown: string): string => shown,
			keyOfUri: (uri: string): string | null => uri.startsWith("file:///p/") ? uri.byteSlice(10, uri.byteLength) : null,
			shown: (key: string): string => key,
			inProject: (uri: string): boolean => uri.startsWith("file:///p/"),
		};
	}
}
