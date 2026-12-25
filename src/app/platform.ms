import { createContext, useContext } from "../../../neon/src/render/context";
import { Clip } from "../commands/index";
import { Link } from "../lsp/session";
import { CloseQuestion } from "../model/workspace/closing";
import { Disk } from "../model/workspace/disk";

// The app's own window, where it has one. `guard` hands it what answers each request to close, `ask`
// shows the question over it, `closeWithoutTab` closes it where the key that closes a tab does so, and
// `setTitle` writes its title bar.
export interface OwnWindow {
	guard: (mayClose: () => boolean) => void;
	ask: (question: CloseQuestion) => Result<int32, string>;
	closeWithoutTab: (() => void) | null;
	setTitle: (title: string) => void;
}

export interface Platform {
	disk: Disk;
	clip: Clip;
	fail: (message: string) => void;
	link: ((command: string) => Link | null) | null;
	rootUri: string | null;
	processId: int32 | null;
	window?: OwnWindow | null;
}

export const PlatformContext = createContext<Platform>();

export function usePlatform(): Platform {
	return useContext(PlatformContext);
}
