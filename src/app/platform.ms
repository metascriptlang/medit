import { createContext, useContext } from "../../../neon/src/render/context";
import { Clip } from "../commands/index";
import { Link } from "../lsp/session";
import { Disk } from "../model/workspace/disk";

export interface Platform {
	disk: Disk;
	clip: Clip;
	fail: (message: string) => void;
	link: ((command: string) => Link | null) | null;
	rootUri: string | null;
	processId: int32 | null;
}

export const PlatformContext = createContext<Platform>();

export function usePlatform(): Platform {
	return useContext(PlatformContext);
}
